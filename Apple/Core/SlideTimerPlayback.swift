import Foundation

/// A service take shares one clock across its displays. An independent take gets its own clock.
struct SlideTimerKey: Hashable {
    let takeID: String
    let channel: LiveChannel
}

struct SlideTimerPlan {
    let seconds: Double
    let cue: LiveCue
    let source: ServicePlan
    let item: ServiceItem
    let nextSlide: StudioSlide
    var outputs: [Int]
}

extension StudioSession {
    func slideTimerPlans() -> [SlideTimerKey: SlideTimerPlan] {
        var plans: [SlideTimerKey: SlideTimerPlan] = [:]
        for (index, output) in outputs.enumerated() {
            for channel in [LiveChannel.slide, .announcement] {
                let candidate = channel == .slide ? output.live : output.channels?.announcement
                guard let cue = candidate, cue.restoreTextOnStep != true,
                      cue.followsServiceTiming != true || output.displayLook.followsService else { continue }
                let key = SlideTimerKey(takeID: cue.takeID, channel: channel)
                if plans[key] != nil {
                    plans[key]?.outputs.append(index)
                    continue
                }
                let source: ServicePlan
                if let libraryID = cue.librarySourceID {
                    guard let entry = savedPresentations?.first(where: { $0.id == libraryID }) else { continue }
                    source = entry.playbackPlan
                } else {
                    guard cue.serviceID == service.id else { continue }
                    source = service
                }
                guard let item = source.items.first(where: { $0.id == cue.itemID }) else { continue }
                guard let current = item.slides.firstIndex(where: { $0.id == cue.slide.id }),
                      let seconds = item.slides[current].autoAdvanceSeconds else { continue }
                // A marked announcement sequence can run alongside the song on the same display.
                // Explicitly sending a deck as announcements uses every slide in that deck.
                let eligible: (Int) -> Bool = { i in
                    cue.hasExplicitDestination == true || cue.backgroundOnly ||
                        item.playsAsAnnouncement(item.slides[i]) == (channel == .announcement)
                }
                let next = item.slides.indices.dropFirst(current + 1).first(where: eligible)
                    ?? (item.loopsSlides ? item.slides.indices.prefix(current).first(where: eligible) : nil)
                guard let next else { continue }
                plans[key] = SlideTimerPlan(seconds: seconds, cue: cue, source: source, item: item, nextSlide: item.slides[next], outputs: [index])
            }
        }
        return plans
    }

    mutating func advanceTimer(_ key: SlideTimerKey, plan: SlideTimerPlan) {
        let slide = plan.nextSlide
        var cue = snapshot(item: plan.item, slide: slide, backgroundOnly: plan.cue.backgroundOnly, in: plan.source)
        cue.librarySourceID = plan.cue.librarySourceID
        cue.followsServiceTiming = plan.cue.followsServiceTiming
        cue.hasExplicitDestination = plan.cue.hasExplicitDestination
        let position = ServicePlaybackPosition(serviceID: plan.source.id, slideID: slide.id, takeID: cue.takeID)
        for index in plan.outputs {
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
    }
    private var pending: [SlideTimerKey: Pending] = [:]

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
