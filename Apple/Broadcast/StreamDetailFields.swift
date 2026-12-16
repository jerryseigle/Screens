import SwiftUI

/// What viewers are told about a stream. Settings › Streaming uses it for the usual details and the sheet on the Live page
/// for one stream, so both ask the same things the same way.
struct StreamDetailFields: View {
    let details: StreamDetails
    /// Saves the fields given, as set_stream_details or set_usual_stream_details does.
    let set: (JSONRecord) -> Void
    /// Opens the panel that chooses the picture.
    let choosePicture: () -> Void
    /// YouTube is one of the places, so its own questions are asked too.
    var youTube = true
    /// A scheduled broadcast keeps the choices YouTube made with it, so only what can change is shown.
    var editing = false
    /// The day {date} becomes.
    var day = Date()

    var body: some View {
        Section {
            TextField("Title", text: field("title", details.title), prompt: Text("What viewers see"))
            if details.title.contains(StreamDetails.dateMark) {
                LabeledContent("Viewers see", value: details.filled(on: day).title)
            } else if !editing {
                LabeledContent {
                    Button("Add the Date") { set(["title": (details.title + " – " + StreamDetails.dateMark).trimmingCharacters(in: CharacterSet(charactersIn: " –"))]) }
                } label: { Text("Put the day in the title by itself each week.").foregroundStyle(.secondary) }
            }
            if youTube {
                TextField("Description", text: field("description", details.description), prompt: Text("Optional"), axis: .vertical).lineLimit(2...5)
                picture
            }
        }
        if youTube {
            Section {
                Picker(selection: field("privacy", details.privacy.rawValue)) {
                    ForEach(StreamDetails.Privacy.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                } label: {
                    Text("Who can watch")
                    Text(details.privacy.detail)
                }
                Picker(selection: Binding(get: { details.madeForKids.map { $0 ? "yes" : "no" } ?? "" }, set: { if !$0.isEmpty { set(["made_for_kids": $0 == "yes"]) } })) {
                    if details.madeForKids == nil { Text("Choose…").tag("") }
                    Text("No").tag("no")
                    Text("Yes").tag("yes")
                } label: {
                    Text("Made for kids")
                    Text(details.madeForKids == true ? "YouTube turns off chat and comments." : "YouTube asks this for every video.")
                }
                if !editing { more }
            } header: { Text("YouTube") }
        }
    }

    @ViewBuilder private var more: some View {
        Picker("Category", selection: field("category_id", details.categoryID)) {
            ForEach(StreamDetails.categories, id: \.id) { Text($0.title).tag($0.id) }
        }
        Picker(selection: field("latency", details.latency.rawValue)) {
            ForEach(StreamDetails.Latency.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
        } label: {
            Text("Delay for viewers")
            Text("Normal is the smoothest to watch. Low lets you answer the chat sooner.")
        }
        Toggle("Let viewers pause and go back", isOn: field("dvr", details.dvr))
        Toggle(isOn: field("go_live_automatically", details.goLiveAutomatically)) {
            Text("Go live as soon as the picture arrives")
            Text("Off lets you check the picture in YouTube Studio first, then press Go Live on the Live page.")
        }
        Toggle(isOn: field("end_automatically", details.endAutomatically)) {
            Text("End on YouTube if the picture stops")
            Text("Leave this off so losing the internet for a minute doesn't end the service.")
        }
    }

    private var picture: some View {
        LabeledContent {
            HStack(spacing: 10) {
                if let file = StreamPictures.file(details.picture), let image = CGImageSourceCreateWithURL(file as CFURL, nil).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }) {
                    Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: 112, height: 63).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        #if os(macOS)
                        Button("Change…", action: choosePicture)
                        #endif
                        Button("Remove") { set(["picture_path": ""]) }
                    }
                } else {
                    #if os(macOS)
                    Button("Choose Picture…", action: choosePicture)
                    #endif
                }
            }
        } label: {
            Text("Picture")
            Text(editing ? "Choose one to replace the picture on YouTube." : "What people see before they press play. YouTube makes its own without one.")
        }
    }

    private func field<Value>(_ name: String, _ value: Value) -> Binding<Value> {
        Binding(get: { value }, set: { set([name: $0]) })
    }
}
