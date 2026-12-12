import Darwin
import Dispatch

/// A view-owned worker must stop even when its host destroys the JS runtime
/// without running cleanup. SIGURG is harmless before the handler is installed.
final class ManagedLifetime {
    private let timer: DispatchSourceTimer
    private let pulse: DispatchSourceSignal
    private let parent: DispatchSourceProcess

    init() {
        let owner = getppid()
        guard owner > 1 else { _exit(125) }

        let queue = DispatchQueue(label: "LocalTranslate.managed-lifetime", qos: .userInitiated)
        signal(SIGURG, SIG_IGN)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let pulse = DispatchSource.makeSignalSource(signal: SIGURG, queue: queue)
        let parent = DispatchSource.makeProcessSource(identifier: owner, eventMask: .exit, queue: queue)
        self.timer = timer
        self.pulse = pulse
        self.parent = parent

        // Exit the whole worker, including any blocked native/Metal work.
        timer.setEventHandler { _exit(125) }
        timer.schedule(deadline: .now() + .seconds(4))
        pulse.setEventHandler { timer.schedule(deadline: .now() + .seconds(4)) }
        parent.setEventHandler { _exit(125) }
        timer.activate()
        pulse.activate()
        parent.activate()

        guard getppid() == owner else { _exit(125) }
    }

    deinit {
        pulse.cancel()
        parent.cancel()
        timer.cancel()
    }
}
