import Foundation

/// A service take shares one clock across its displays. An independent take gets its own clock.
struct SlideTimerKey: Hashable {
    let takeID: String
    let channel: LiveChannel
}

struct SlideTimerPlan {
    let seconds: Double
    let cue: LiveCue
    let itemIndex: Int
    let nextIndex: Int
    var outputs: [Int]
}

extension StudioSession {
    func slideTimerPlans() -> [SlideTimerKey: SlideTimerPlan] {
        var plans: [SlideTimerKey: SlideTimerPlan] = [:]
        for (index, output) in outputs.enumerated() {
            for channel in [LiveChannel.slide, .announcement] {
                let candidate = channel == .slide ? output.live : output.channels?.announcement
                guard let cue = candidate, cue.serviceID == service.id, cue.restoreTextOnStep != true,
                      cue.followsServiceTiming != true || output.displayLook.followsService else { continue }
                let key = SlideTimerKey(takeID: cue.takeID, channel: channel)
                if plans[key] != nil {
                    plans[key]?.outputs.append(index)
                    continue
                }
                guard let itemIndex = service.items.firstIndex(where: { $0.id == cue.itemID }) else { continue }
                let item = service.items[itemIndex]
                guard let current = item.slides.firstIndex(where: { $0.id == cue.slide.id }),
                      let seconds = item.slides[current].autoAdvanceSeconds else { continue }
                // A marked announcement sequence can run alongside the song on the same display.
                // Explicitly sending a deck as announcements uses every slide in that deck.
                let eligible: (Int) -> Bool = { i in
                    !item.slides[i].isDisabled && (cue.hasExplicitDestination == true || cue.backgroundOnly ||
                        item.playsAsAnnouncement(item.slides[i]) == (channel == .announcement))
                }
                let next = item.slides.indices.dropFirst(current + 1).first(where: eligible)
                    ?? (item.loopsSlides ? item.slides.indices.prefix(current).first(where: eligible) : nil)
                guard let next else { continue }
                plans[key] = SlideTimerPlan(seconds: seconds, cue: cue, itemIndex: itemIndex, nextIndex: next, outputs: [index])
            }
        }
        return plans
    }

    mutating func advanceTimer(_ key: SlideTimerKey, plan: SlideTimerPlan) {
        let item = service.items[plan.itemIndex]
        let slide = item.slides[plan.nextIndex]
        var cue = snapshot(item: item, slide: slide, backgroundOnly: plan.cue.backgroundOnly)
        cue.followsServiceTiming = plan.cue.followsServiceTiming
        cue.hasExplicitDestination = plan.cue.hasExplicitDestination
        let position = ServicePlaybackPosition(serviceID: service.id, slideID: slide.id, takeID: cue.takeID)
        // A stage-only slide reaches only the stage screens. After one, the service's own position brings every
        // following display the next slide is meant for, as Next does, so the audience catches up.
        var targets = plan.outputs.filter { slide.goes(to: outputs[$0]) }
        if key.channel == .slide, plan.cue.slide.isStageOnly, plan.cue.followsServiceTiming == true, servicePlayback?.takeID == key.takeID {
            targets = Array(Set(targets).union(serviceFollowerIndices.filter { slide.goes(to: outputs[$0]) })).sorted()
        }
        for index in targets {
            let ownsAnnouncementPosition = outputs[index].announcementPlayback?.takeID == key.takeID
            switch key.channel {
            case .announcement:
                outputs[index].takeAnnouncement(cue)
                if ownsAnnouncementPosition { outputs[index].announcementPlayback = position }
            default:
                let announcementPosition = outputs[index].announcementPlayback
                outputs[index].take(cue)
                outputs[index].announcementPlayback = announcementPosition
            }
        }
        if servicePlayback?.takeID == key.takeID { servicePlayback = position }
    }
}

extension StudioSession {
    func timedSlidePlan(outputID: String, channel: LiveChannel) -> SlideTimerPlan? {
        guard let index = outputs.firstIndex(where: { $0.id == outputID }) else { return nil }
        return slideTimerPlans().first { $0.key.channel == channel && $0.value.outputs.contains(index) }?.value
    }
}

@MainActor
final class SlideTimers {
    private struct Pending {
        let seconds: Double
        let task: Task<Void, Never>
        var started = Date()
    }
    private var pending: [SlideTimerKey: Pending] = [:]
    /// When each waiting slide will advance, for the Coming up strip.
    var deadlines: [SlideTimerKey: Date] { pending.mapValues { $0.started.addingTimeInterval($0.seconds) } }

    deinit { for timer in pending.values { timer.task.cancel() } }

    func synchronize(with plans: [SlideTimerKey: SlideTimerPlan], fire: @escaping @MainActor (SlideTimerKey) -> Void) {
        for (key, timer) in pending where plans[key]?.seconds != timer.seconds {
            timer.task.cancel()
            pending.removeValue(forKey: key)
        }
        for (key, plan) in plans where pending[key] == nil {
            let seconds = plan.seconds
            let task = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                fire(key)
            }
            pending[key] = Pending(seconds: seconds, task: task)
        }
    }
}
