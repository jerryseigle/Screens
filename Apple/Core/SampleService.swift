import Foundation

extension StudioSession {
    static var sample: StudioSession {
        func item(_ id: String, _ title: String, _ section: String, _ kind: ItemKind,
                  _ theme: SlideTheme, _ content: [(String, String)]) -> ServiceItem {
            let slides = content.enumerated().map { index, entry in
                let slideID = "\(id)-\(index + 1)"
                return StudioSlide(id: slideID, label: entry.0, theme: theme, objects: [
                    TextObject(id: "\(slideID)-text", text: entry.1, fontSize: entry.0 == "Title" ? 142 : 72,
                               typeface: entry.0 == "Title" ? .serif : nil)
                ], triggersTheme: index == 0)
            }
            return ServiceItem(id: id, title: title, section: section, kind: kind, slides: slides)
        }

        let welcome = item("welcome", "Welcome", "Gathering", .announcement, .ember, [
            ("Welcome", "Welcome home"), ("Greeting", "We’re glad you’re here.")
        ])
        var announcements = item("announcements", "Community announcements", "Gathering", .announcement, .gathering, [
            ("Community", "This week in our community"), ("Invitation", "Join us after the service")
        ])
        announcements.announcementMode = .include
        // An editable announcement demonstrates how headings, accents and copy fit on one slide.
        let announcementID = announcements.slides[0].id
        announcements.slides[0].objects = [
            TextObject(id: announcementID + "-line", text: "", x: 0.126, y: 0.255, z: 0,
                       color: "#ABE5D5", kind: .rectangle, width: 0.092, height: 0.012),
            TextObject(id: announcementID + "-section", text: "COMMUNITY", x: 0.40, y: 0.31, z: 1,
                       color: "#D8EBE6", fontSize: 32, width: 0.64, alignment: .left, weight: .bold),
            TextObject(id: announcementID + "-text", text: "Care for our\ncommunity", x: 0.47, y: 0.53, z: 2,
                       fontSize: 120, typeface: .serif, width: 0.78, alignment: .left),
            TextObject(id: announcementID + "-invitation", text: "Pack care kits with us after service.", x: 0.42, y: 0.76, z: 3,
                       fontSize: 38, width: 0.68, alignment: .left, weight: .regular)
        ]
        let grace = item("amazing-grace", "Amazing Grace", "Worship", .song, .aurora, [
            ("Title", "Amazing Grace"),
            ("Verse 1", "Amazing grace! how sweet the sound,\nThat saved a wretch like me!"),
            ("Verse 1", "I once was lost, but now am found,\nWas blind, but now I see."),
            ("Verse 2", "’Twas grace that taught my heart to fear,\nAnd grace my fears relieved."),
            ("Verse 2", "How precious did that grace appear\nThe hour I first believed!"),
            ("Verse 3", "Through many dangers, toils and snares,\nI have already come."),
            ("Verse 3", "’Tis grace hath brought me safe thus far,\nAnd grace will lead me home."),
            ("Verse 4", "The Lord has promised good to me,\nHis word my hope secures."),
            ("Verse 4", "He will my shield and portion be,\nAs long as life endures.")
        ])
        let vision = item("vision", "Be Thou My Vision", "Worship", .song, .forest, [
            ("Verse 1", "Be Thou my vision, O Lord of my heart;\nNaught be all else to me, save that Thou art."),
            ("Verse 1", "Thou my best thought, by day or by night,\nWaking or sleeping, Thy presence my light.")
        ])
        let scripture = item("psalm-23", "Psalm 23", "Word", .scripture, .ocean, [
            ("Psalm 23:1 · KJV", "The LORD is my shepherd;\nI shall not want."),
            ("Psalm 23:2 · KJV", "He maketh me to lie down in green pastures:\nhe leadeth me beside the still waters."),
            ("Psalm 23:3 · KJV", "He restoreth my soul:\nhe leadeth me in the paths of righteousness for his name’s sake.")
        ])
        let message = item("still-waters", "Beside Still Waters", "Word", .message, .dusk, [
            ("Title", "Beside Still Waters"), ("Reflection", "Where do you find rest?")
        ])
        let sending = item("benediction", "Benediction", "Sending", .scripture, .ink, [
            ("Numbers 6:24 · KJV", "The LORD bless thee, and keep thee.")
        ])
        return StudioSession(service: ServicePlan(id: "screens-sample-sunday", title: "Sunday Worship", items: [
            welcome, announcements, grace, vision, scripture, message, sending
        ]), outputs: [
            StudioOutput(id: "main", name: "Main Auditorium", live: nil),
            StudioOutput(id: "stage", name: "Stage Display", live: nil)
        ], selectedItemID: grace.id, selectedSlideID: grace.slides.first?.id, selectedOutputID: "main")
    }
}
