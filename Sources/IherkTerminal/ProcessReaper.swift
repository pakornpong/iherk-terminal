import Foundation
import Darwin

/// Tears down a shell session together with everything it spawned.
///
/// SwiftTerm's `LocalProcess.terminate()` only sends `SIGTERM` to the shell's
/// own pid. That is not enough for a terminal emulator:
///
///   * an interactive `zsh -il` ignores `SIGTERM`, so the shell survives;
///   * the jobs it starts (`npm run dev`, `vite`, `nodemon`, …) each get their
///     own process group under job control, so they never see the signal at
///     all.
///
/// The result was that closing a tab left whole dev-server trees running and
/// holding their ports, while the pty master fd leaked along with them.
///
/// Targets are found two ways, and the union is signalled:
///
///   * **controlling terminal** — every process attached to this session's pty
///     slave, which is what a real terminal hangs up when its window closes.
///     This is the reliable one: it still finds the dev server after the shell
///     itself has exited and its children were reparented to `launchd`.
///   * **process tree** — descendants of the shell pid, which also catches a
///     child that detached itself from the terminal with `setsid`.
///
/// They get `SIGHUP` first (the signal a vanishing pty sends), then `SIGKILL`
/// for whatever is still standing after a grace period. The shell is finally
/// reaped so it does not linger as a `<defunct>` child of the app.
enum ProcessReaper {

    /// `dev_t` value meaning "no controlling terminal" (NODEV).
    private static let noDevice: dev_t = -1

    // MARK: Registry of live sessions

    /// Shell pid -> controlling tty device of its pty.
    private static let lock = NSLock()
    private static var liveRoots: [pid_t: dev_t] = [:]

    /// Record a freshly spawned shell so app termination can find it even if
    /// its tab was never closed.
    static func register(pid: pid_t, ttyDev: dev_t) {
        guard pid > 0 else { return }
        lock.lock()
        liveRoots[pid] = ttyDev
        lock.unlock()
    }

    static func unregister(_ pid: pid_t) {
        guard pid > 0 else { return }
        lock.lock()
        liveRoots.removeValue(forKey: pid)
        lock.unlock()
    }

    /// The device number of the pty slave behind `masterFD`, or `NODEV`.
    /// Call this while the session is alive — once the master fd is closed the
    /// slave name is gone.
    static func ttyDevice(forMaster masterFD: Int32) -> dev_t {
        guard masterFD >= 0, let name = ptsname(masterFD) else { return noDevice }
        var info = stat()
        guard stat(name, &info) == 0 else { return noDevice }
        return info.st_rdev
    }

    // MARK: Public entry points

    /// Tear down `root`, everything on its terminal, and its descendants.
    /// Returns immediately; the `SIGKILL` sweep runs on a background queue
    /// after `grace`.
    static func reap(root: pid_t, ttyDev: dev_t, grace: TimeInterval = 1.5) {
        unregister(root)
        guard let plan = plan(for: [root: ttyDev]) else { return }

        deliver(plan, signal: SIGHUP, thenContinue: true)

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + grace) {
            let survivors = plan.pids.filter { isAlive($0) }
            if !survivors.isEmpty {
                deliver(Plan(pids: survivors, groups: plan.groups), signal: SIGKILL, thenContinue: false)
            }
            harvest([root])
        }
    }

    /// Tear down every registered session and wait for it to actually die.
    ///
    /// Used from `applicationWillTerminate`, where there is no later run-loop
    /// turn to finish an asynchronous sweep — once the app image is gone,
    /// anything left running is orphaned for good.
    ///
    /// The grace period is short because the user is watching: a shell that
    /// honours `SIGHUP` is gone in milliseconds and the poll below returns
    /// immediately, and a wedged one would stall Quit for the full period
    /// before `SIGKILL` settles it either way.
    static func reapAllNow(grace: TimeInterval = 0.6) {
        lock.lock()
        let roots = liveRoots
        liveRoots.removeAll()
        lock.unlock()

        guard !roots.isEmpty, let plan = plan(for: roots) else { return }

        deliver(plan, signal: SIGHUP, thenContinue: true)

        // Poll rather than sleeping out the whole grace period: a shell that
        // exits cleanly usually does so within a few milliseconds.
        let deadline = Date().addingTimeInterval(grace)
        var survivors = plan.pids
        while Date() < deadline {
            survivors = survivors.filter { isAlive($0) }
            if survivors.isEmpty { break }
            usleep(50_000)
        }

        if !survivors.isEmpty {
            deliver(Plan(pids: survivors, groups: plan.groups), signal: SIGKILL, thenContinue: false)
            usleep(100_000)
        }
        harvest(Array(roots.keys))
    }

    // MARK: Building the kill plan

    private struct Plan {
        let pids: [pid_t]
        let groups: Set<pid_t>
    }

    private struct ProcEntry {
        let pid: pid_t
        let ppid: pid_t
        let pgid: pid_t
        let tdev: dev_t
    }

    /// Snapshot the process table and expand the given sessions into the full
    /// set of pids and process groups to signal.
    ///
    /// The snapshot is taken *before* anything is signalled on purpose: once
    /// the shell dies its children are reparented to `launchd`, and a tree
    /// walked after the fact would no longer reach them.
    private static func plan(for sessions: [pid_t: dev_t]) -> Plan? {
        guard !sessions.isEmpty else { return nil }

        let procs = snapshot()
        guard !procs.isEmpty else { return nil }

        let byPID = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var childrenOf: [pid_t: [pid_t]] = [:]
        var byTTY: [dev_t: [pid_t]] = [:]
        for p in procs {
            childrenOf[p.ppid, default: []].append(p.pid)
            if p.tdev != noDevice { byTTY[p.tdev, default: []].append(p.pid) }
        }

        let me = getpid()
        let myGroup = getpgrp()
        let myTTY = byPID[me]?.tdev ?? noDevice

        var pids: [pid_t] = []
        var groups: Set<pid_t> = []
        var seen: Set<pid_t> = []

        func take(_ pid: pid_t) {
            guard pid > 1, pid != me, seen.insert(pid).inserted else { return }
            pids.append(pid)
            if let group = byPID[pid]?.pgid, group > 1, group != myGroup {
                groups.insert(group)
            }
        }

        for (root, ttyDev) in sessions {
            // Everything holding this session's pty as its controlling
            // terminal. Guard against our own tty so a reaper misfire can
            // never hang up the process that runs the app.
            if ttyDev != noDevice, ttyDev != myTTY {
                for pid in byTTY[ttyDev] ?? [] { take(pid) }
            }

            // The shell and its descendants. Only ever reap a shell we spawned
            // ourselves: if the pid is gone and has been recycled by an
            // unrelated process, this check keeps us from killing it.
            guard root > 1, let entry = byPID[root], entry.ppid == me else { continue }
            var walked: Set<pid_t> = []
            var stack: [pid_t] = [root]
            while let pid = stack.popLast() {
                guard pid > 1, pid != me, walked.insert(pid).inserted else { continue }
                take(pid)
                stack.append(contentsOf: childrenOf[pid] ?? [])
            }
        }

        guard !pids.isEmpty else { return nil }
        return Plan(pids: pids, groups: groups)
    }

    private static func snapshot() -> [ProcEntry] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }

        // The table can grow between the sizing call and the read, so ask for
        // noticeably more room than we were quoted.
        let stride = MemoryLayout<kinfo_proc>.stride
        var buffer = [kinfo_proc](repeating: kinfo_proc(), count: (size / stride) + 64)
        var used = buffer.count * stride

        let ok = buffer.withUnsafeMutableBufferPointer { ptr -> Bool in
            sysctl(&mib, 4, ptr.baseAddress, &used, nil, 0) == 0
        }
        guard ok else { return [] }

        let count = min(used / stride, buffer.count)
        return (0..<count).map {
            ProcEntry(
                pid: buffer[$0].kp_proc.p_pid,
                ppid: buffer[$0].kp_eproc.e_ppid,
                pgid: buffer[$0].kp_eproc.e_pgid,
                tdev: buffer[$0].kp_eproc.e_tdev
            )
        }
    }

    // MARK: Signalling

    /// Signal the process groups first — that is what reaches a job the shell
    /// started — then the individual pids as a backstop for anything that
    /// called `setsid` for itself.
    private static func deliver(_ plan: Plan, signal sig: Int32, thenContinue: Bool) {
        for group in plan.groups {
            killpg(group, sig)
            if thenContinue { killpg(group, SIGCONT) }
        }
        for pid in plan.pids {
            kill(pid, sig)
            if thenContinue { kill(pid, SIGCONT) }
        }
    }

    private static func isAlive(_ pid: pid_t) -> Bool {
        // ESRCH means gone; EPERM means alive but not ours. A zombie child
        // still answers signal 0, so callers pair this with `harvest`.
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    /// Collect the exit status of shells we spawned, so a killed session does
    /// not sit in the process table as `<defunct>` for the life of the app.
    private static func harvest(_ roots: [pid_t]) {
        for pid in roots where pid > 1 {
            var status: Int32 = 0
            for _ in 0..<10 {
                if waitpid(pid, &status, WNOHANG) != 0 { break }  // reaped, or not ours
                usleep(20_000)
            }
        }
    }
}
