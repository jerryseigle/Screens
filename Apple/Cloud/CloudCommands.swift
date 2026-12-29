import Foundation

/// Commands for Screens Cloud: the account, workspaces and their sync, Screens Web, and the screens on every computer.
/// Settings › Cloud and the workspace switcher run these same commands, so a chatbot can do everything a person can
/// there. Signing in itself, people, storage and billing are the person's own, on the website.
@MainActor
enum CloudCommands {
    static func register(in store: StudioStore) {
        let account = CloudAccount.shared
        let none = CommandField.structure([])
        let ack = CommandField.structure([CommandField("ok", "boolean", "The change was made.")])
        CloudMedia.register(in: store)

        // MARK: Account

        store.registerNativeTool(name: "get_cloud_status", description: "Read everything Settings › Cloud shows: whether this computer is signed in to Screens Cloud, or waiting for the browser (signing_in); a Mac that Screens Cloud no longer accepts is signed out; whether the pulsing yellow signed-out icon shows beside the workspace menu (signed_out_warning), which opens Settings › Cloud when clicked, the organization (church), person and role, the storage used, its limit and whether it is running low (storage_running_low, when an owner sees Get More Storage…), the open workspace, sync state, unsent changes, whether Screens Web may run this Mac, the open workspace's media, any problem shown in an alert, and where sign-ins and keys are kept (secrets_storage: data_protection, or login_keychain in a copy built without a developer team), never what they are. The website manages people, computers, storage and billing.",
                                 inputs: none, readOnly: true) { _ in account.statusRecord }
        store.registerNativeAsyncTool(name: "check_cloud_account", description: "Read the account, the storage used and the list of workspaces from the cloud now, as Settings › Cloud does when it opens, and return get_cloud_status.",
                                      inputs: none, readOnly: true) { _ in
            if account.isSignedIn {
                try await account.refresh()
                try await Workspaces.shared.refresh()
            }
            return account.statusRecord
        }
        store.registerNativeTool(name: "sign_in_to_cloud", description: "Open the Screens Cloud sign-in page in this computer's browser, as Sign In and Create Account do. The person signs in there and chooses their organization or creates one, and the browser brings them back to Screens signed in. get_cloud_status reports signing_in until then.",
                                 inputs: CommandField.structure([CommandField("create_account", "boolean", "Open the page for making a new account, as Create Account does.", required: false)])) { args in
            try account.signIn(creatingAccount: args["create_account"] as? Bool ?? false)
            return account.statusRecord
        }
        store.registerNativeTool(name: "cancel_cloud_sign_in", description: "Stop waiting for the browser, as Cancel does after Sign In. The page in the browser stops working for this computer.",
                                 inputs: none, outputSchema: ack) { _ in
            account.cancelSignIn()
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "sign_out_of_cloud", description: "Sign this computer out of Screens Cloud, as Sign Out… does after its question. The last edits go out, This Mac opens, and other computers carry on. What is live on each display stays live.",
                                      inputs: none) { _ in
            try await account.signOut()
            return account.statusRecord
        }
        let organizations = CommandField.structure([
            CommandField("organizations", "array", "Every organization the person signed in here is in, with id, name, role (owner or editor) and current.", items: ["type": "object"])])
        store.registerNativeAsyncTool(name: "list_cloud_organizations", description: "List the organizations the person signed in on this Mac belongs to, as Settings › Cloud › Switch Organization shows them. switch_cloud_organization moves this Mac into one.",
                                      inputs: none, outputSchema: organizations) { _ in
            ["organizations": try await account.loadOrganizations().map { ["id": $0.id, "name": $0.name, "role": $0.role, "current": $0.current] as JSONRecord }]
        }
        store.registerNativeAsyncTool(name: "switch_cloud_organization", description: "Move this Mac into another organization the person signed in here belongs to, as Switch in Settings › Cloud › Switch Organization does after its question, with no trip to the website. The last edits go out and This Mac opens, the old organization's Bibles leave this Mac and their places are freed, and that organization's workspaces and Bibles become available. What is live on each display stays live.",
                                      inputs: CommandField.structure([CommandField("church_id", "string", "The organization's id, from list_cloud_organizations.")])) { args in
            try await account.switchOrganization(to: args["church_id"] as? String ?? "")
            return account.statusRecord
        }
        store.registerNativeTool(name: "open_cloud_website", description: "Open a page of the Screens Cloud website in this computer's browser: account (the workspaces, as Manage Account… opens), people, computers, ai (the chatbots that may run Screens), bibles, storage, billing (the plans, as Get More Storage… opens), or web for Screens Web in the open workspace.",
                                 inputs: CommandField.structure([CommandField("page", "string", "The page. Defaults to account.", required: false, choices: ["account", "people", "computers", "ai", "bibles", "storage", "billing", "web"])]),
                                 outputSchema: CommandField.structure([CommandField("address", "string", "The address opened.")])) { args in
            let name = args["page"] as? String ?? "account"
            return ["address": try account.openWebsite(CloudAccount.Page.allCases.first { $0.rawValue == name } ?? .account)]
        }
        store.registerNativeTool(name: "dismiss_cloud_problem", description: "Close the alert Settings › Cloud shows when a cloud action fails, as its OK button does. get_cloud_status reports the alert as problem_title and problem.",
                                 inputs: none, outputSchema: ack) { _ in
            account.dismissProblem()
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "set_computer_name", description: "Rename this computer as the website, Screens Web and the list of screens show it.",
                                      inputs: CommandField.structure([CommandField("name", "string", "The new name, such as Booth Mac.")]), outputSchema: ack) { args in
            try await account.renameComputer(args["name"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeTool(name: "set_remote_control", description: "Let others in the open workspace run this Mac's service from anywhere, from Screens on another Mac or from Screens Web in a browser: they see what is live and can take slides, run macros and clear layers. Off until the operator turns it on. It is the Let others run this Mac switch in Settings › Remote Control. Turning it off, as Stop in the Display panel does, ends it for everyone running this Mac now, and what is live stays up. get_cloud_status lists them as visitors.",
                                 inputs: CommandField.structure([CommandField("enabled", "boolean", "Let others run this Mac.")]), outputSchema: ack) { args in
            let enabled = args["enabled"] as? Bool ?? false
            if !enabled { MacVisitors.shared.endAll() }
            account.update { $0.remoteControl = enabled }
            WorkspaceSync.shared.reconnect()
            return ["ok": true]
        }
        registerOtherMacs(in: store)
        LiveVideoAddOn.shared.register(in: store)
        DirectorVoiceAddOn.shared.register(in: store)
        registerWorkspaces(in: store)
        registerScreens(in: store)
    }

    // MARK: Running another Mac

    private static func registerOtherMacs(in store: StudioStore) {
        let account = CloudAccount.shared, other = OtherMac.shared
        let ack = CommandField.structure([CommandField("ok", "boolean", "The change was made.")])
        let none = CommandField.structure([])
        store.registerNativeTool(name: "set_remote_video", description: "Show this Mac's video inputs, such as its cameras, as small live pictures to people running it from another Mac. It is the Show them live video switch in Settings › Remote Control, and works while Let others run this Mac is on. Off until the operator turns it on.",
                                 inputs: CommandField.structure([CommandField("enabled", "boolean", "Show live video.")]), outputSchema: ack) { args in
            let enabled = args["enabled"] as? Bool ?? false
            account.update { $0.liveVideo = enabled }
            if !enabled { VideoToVisitors.shared.stopAll() }
            return ["ok": true]
        }
        let status = CommandField.structure([
            CommandField("available", "array", "Macs in the open workspace that can be run from here now, as the Display panel's menu lists them.", items: CommandField.structure([
                CommandField("computer_id", "string", "Use with run_other_mac."), CommandField("name", "string", "The Mac's name."), CommandField("person", "string", "Who is signed in there.")])),
            CommandField("computers", "array", "Every other Mac in the organization, as the Display panel's menu lists them.", items: CommandField.structure([
                CommandField("computer_id", "string", "Use with run_other_mac."), CommandField("name", "string", "The Mac's name."), CommandField("person", "string", "Who is signed in there."),
                CommandField("presence", "string", "on: it can be run now (a green icon). closed: it is on with this workspace open, but doesn't let others run it or has an older Screens (green). off (red).", choices: OtherMac.Presence.allCases.map(\.rawValue))])),
            CommandField("display_ids", "array", "The displays the Display panel shows: those of the chosen Mac, and any set to show on every Mac (set_output_screen).", items: ["type": "string"]),
            CommandField("messages_sent", "integer", "Messages sent to other Macs since Screens opened. It stays the same while the chosen Mac is off."),
            CommandField("preview_display_id", "string", "Set when the chosen Mac has no displays of its own: the one shown as Preview to practice with.", required: false),
            CommandField("computer_id", "string", "The chosen Mac. Left out while it is this one.", required: false),
            CommandField("name", "string", "Its name.", required: false),
            CommandField("connection", "string", "connecting, running, lost while it can't be reached (it keeps showing what was up), or off while its displays are only being prepared: live commands show a preview here and nothing is sent.", required: false, choices: OtherMac.Connection.allCases.map(\.rawValue)),
            CommandField("others", "array", "Others running the same Mac now.", items: ["type": "string"]),
            CommandField("service_id", "string", "The service open there.", required: false),
            CommandField("open_displays", "object", "Displays open there and what each is open on.", required: false),
            CommandField("music_playing", "boolean", "Music is playing there.", required: false),
            CommandField("track", "string", "Its track.", required: false), CommandField("music_level", "number", "Its music level.", required: false),
            CommandField("streaming", "boolean", "It is streaming.", required: false), CommandField("recording", "boolean", "It is recording.", required: false),
            CommandField("shares_video", "boolean", "Someone there turned on live video.", required: false),
            CommandField("video", "string", "Live video from there, which Live Preview in the Video tab turns on (set_video_live_preview).", required: false, choices: OtherMacVideo.State.allCases.map(\.rawValue)),
            CommandField("video_notice", "string", "Why there is no live video, as the Video tab says.", required: false),
            CommandField("video_inputs", "array", "Its video inputs, for show_video_input.", required: false, items: ["type": "object"]),
            CommandField("audio_inputs", "array", "Its audio inputs, for update_audio_input mode and level_db.", required: false, items: ["type": "object"]),
        ])
        store.registerNativeTool(name: "get_running_mac", description: "Read which Mac the operator is running from here, as the Display panel shows: this one, or another Mac in the open workspace that lets others run it. While running another Mac, the commands that run a service (slides, playback, media, clearing, timers, messages, macros, overlays, music, streaming) act there, and what is live, such as list_outputs, get_output_state and get_service_playback, is read from there. Editing, settings and windows stay on this Mac. A Mac that is off can be chosen to prepare its displays.",
                                 inputs: none, outputSchema: status, readOnly: true) { _ in other.statusRecord }
        store.registerNativeTool(name: "run_other_mac", description: "Choose whose displays to work with, as the menu at the top of the Display panel does: another Mac from get_running_mac, as if sitting at it, or this one when computer_id is left out. A Mac that is off is prepared instead: its displays' Looks, stage layouts and screens can be set up, slides show only as a preview here and nothing is sent to it. Run this again when it is on, as Run It does. What is live on either Mac stays up.",
                                 inputs: CommandField.structure([CommandField("computer_id", "string", "A Mac from get_running_mac. Omit to go back to this Mac.", required: false),
                                                                  CommandField("prepare", "boolean", "Only prepare its displays, even while it is on, as Prepare does.", required: false)]), outputSchema: status) { args in
            if let id = args["computer_id"] as? String, !id.isEmpty { try other.run(id, preparing: args["prepare"] as? Bool ?? false) } else { other.stop() }
            return other.statusRecord
        }
    }

    // MARK: Workspaces

    private static func registerWorkspaces(in store: StudioStore) {
        let workspaces = Workspaces.shared, sync = WorkspaceSync.shared, account = CloudAccount.shared
        let none = CommandField.structure([])
        let ack = CommandField.structure([CommandField("ok", "boolean", "The change was made.")])
        let workspaceID = CommandField("workspace_id", "string", "A workspace ID from list_workspaces.")
        let workspace = CommandField.structure([
            workspaceID, CommandField("name", "string", "Workspace name."), CommandField("open", "boolean", "Open on this computer."),
            CommandField("in_cloud", "boolean", "Kept in the cloud for every signed-in computer, rather than only here."),
            CommandField("on_this_computer", "boolean", "Already here, so it opens without the internet. Others download first."),
            CommandField("unsent_changes", "integer", "Edits made here that haven't reached the cloud."),
            CommandField("byte_count", "integer", "The space its media takes in the cloud.", required: false),
            CommandField("changed_at", "string", "When anyone last changed it.", required: false),
        ])
        func id(_ args: JSONRecord) -> String { args["workspace_id"] as? String ?? "" }

        store.registerNativeAsyncTool(name: "list_workspaces", description: "List the workspaces in Settings › Cloud › Workspaces and which one is open. Each is its own library of services, presentations, themes, Looks, show setup and music. this_mac is this computer's own, which never goes to the cloud.",
                                      inputs: none, outputSchema: CommandField.structure([CommandField("workspaces", "array", "Workspaces.", items: workspace)]), readOnly: true) { _ in
            // Without the internet, the list is as it was last read.
            try? await workspaces.refresh()
            return ["workspaces": workspaces.all.map(workspaces.record)]
        }
        store.registerNativeAsyncTool(name: "create_workspace", description: "Make an empty workspace and open it, as New workspace does: one blank service, with this computer's displays, Looks and themes to start from. Keep it in the cloud for every signed-in computer, or only on this one. To start from another workspace, use duplicate_workspace.",
                                      inputs: CommandField.structure([CommandField("name", "string", "Workspace name, such as Sunday Services."),
                                                                      CommandField("in_cloud", "boolean", "Keep it in the cloud. Defaults to true while signed in.", required: false)]), outputSchema: workspace) { args in
            let made = try await workspaces.create(name: args["name"] as? String ?? "", inCloud: args["in_cloud"] as? Bool ?? account.isSignedIn)
            return workspaces.record(workspaces.find(made.id) ?? made)
        }
        store.registerNativeAsyncTool(name: "duplicate_workspace", description: "Make a copy of any workspace and open it, as Duplicate… in a workspace's menu in Settings › Cloud › Workspaces does: all its services, presentations, themes, Looks, show setup and music. The original stays as it is. Keep the copy in the cloud for every signed-in computer, or only on this one.",
                                      inputs: CommandField.structure([workspaceID,
                                                                      CommandField("name", "string", "The copy's name. Defaults to the workspace's name with copy after it.", required: false),
                                                                      CommandField("in_cloud", "boolean", "Keep the copy in the cloud. Defaults to true while signed in.", required: false)]), outputSchema: workspace) { args in
            if workspaces.find(id(args)) == nil { try? await workspaces.refresh() }
            let made = try await workspaces.duplicate(id(args), name: args["name"] as? String ?? workspaces.copyName(of: id(args)), inCloud: args["in_cloud"] as? Bool ?? account.isSignedIn)
            return workspaces.record(workspaces.find(made.id) ?? made)
        }
        store.registerNativeAsyncTool(name: "open_workspace", description: "Open a workspace on this computer. Unsent edits go out first, one that isn't on this computer downloads, and what is live on each display stays live. Use this_mac for this computer's own library.",
                                      inputs: CommandField.structure([workspaceID]), outputSchema: workspace) { args in
            if workspaces.find(id(args)) == nil { try? await workspaces.refresh() }
            try await workspaces.open(id(args))
            return workspaces.record(workspaces.open)
        }
        store.registerNativeAsyncTool(name: "rename_workspace", description: "Rename a workspace, on every computer when it is in the cloud.",
                                      inputs: CommandField.structure([workspaceID, CommandField("name", "string", "New name.")]), outputSchema: ack) { args in
            try await workspaces.rename(id(args), args["name"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "keep_workspace_in_cloud", description: "Move a workspace kept only on this computer to the cloud, as Keep in the Cloud… does, so every signed-in computer can open it. It opens here and starts syncing. Its ID changes, so use the one returned.",
                                      inputs: CommandField.structure([workspaceID]), outputSchema: workspace) { args in
            try await workspaces.keepInCloud(id(args))
            return workspaces.record(workspaces.open)
        }
        store.registerNativeAsyncTool(name: "remove_workspace_copy", description: "Remove a cloud workspace's copy from this computer to free space. It stays in the cloud and downloads again when opened. One with edits that haven't reached the cloud is refused unless discard_unsent is true.",
                                      inputs: CommandField.structure([workspaceID, CommandField("discard_unsent", "boolean", "Remove it even though edits made here would be lost.", required: false)]), outputSchema: ack) { args in
            try await workspaces.removeFromThisMac(id(args), discardingUnsent: args["discard_unsent"] as? Bool ?? false)
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "delete_workspace", description: "Delete a workspace and everything in it: from the cloud for everyone, which only an owner can do, or from this computer when it is kept only here. This can't be undone; ask first. If it is open, This Mac opens.",
                                      inputs: CommandField.structure([workspaceID]), outputSchema: ack) { args in
            try await workspaces.delete(id(args))
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "sync_now", description: "Send unsent edits and take in edits and media from other computers now, as Sync Now does.",
                                      inputs: none) { _ in
            await sync.sync()
            await CloudMedia.shared.sync(now: true)
            return account.statusRecord
        }
        store.registerNativeTool(name: "set_sync_paused", description: "Pause or resume syncing on this computer, as Pause and Resume do. While paused, edits stay here and go out when syncing resumes.",
                                 inputs: CommandField.structure([CommandField("paused", "boolean", "Pause syncing.")]), outputSchema: ack) { args in
            sync.setPaused(args["paused"] as? Bool ?? false)
            return ["ok": true]
        }

        let change = CommandField("change_id", "integer", "A change ID from list_replaced_changes.")
        store.registerNativeAsyncTool(name: "list_replaced_changes", description: "List edits in the open cloud workspace that a later edit to the same thing replaced, newest first, so one can be brought back, as the website shows under Replaced changes.",
                                      inputs: none, outputSchema: CommandField.structure([CommandField("changes", "array", "Replaced changes.", items: CommandField.structure([
                                        CommandField("change_id", "integer", "Replaced change ID."), CommandField("record", "string", "What it changed, such as service:ID."),
                                        CommandField("name", "string", "Its title, when it has one.", required: false),
                                        CommandField("edited_by", "string", "Who made it."), CommandField("replaced_by", "string", "Whose edit replaced it."),
                                        CommandField("edited_at", "string", "When it was made."), CommandField("deleted", "boolean", "It removed the item."),
                                      ]))]), readOnly: true) { _ in
            ["changes": try await sync.replaced().map { entry -> JSONRecord in
                let edited = ((entry["edited_at"] as? NSNumber)?.doubleValue ?? 0) / 1000
                var row: JSONRecord = ["change_id": (entry["id"] as? NSNumber)?.intValue ?? 0, "record": entry["key"] as? String ?? "",
                                       "edited_by": entry["edited_by"] as? String ?? "", "replaced_by": entry["replaced_by"] as? String ?? "",
                                       "edited_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: edited)), "deleted": entry["deleted"] as? Bool ?? false]
                row["name"] = entry["name"] as? String
                return row
            }]
        }
        store.registerNativeAsyncTool(name: "restore_replaced_change", description: "Bring back a replaced edit. It becomes the newest edit on every computer.",
                                      inputs: CommandField.structure([change]), outputSchema: ack) { args in
            try await sync.restoreReplaced((args["change_id"] as? NSNumber)?.intValue ?? 0)
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "discard_replaced_change", description: "Remove a replaced edit from the list without bringing it back.",
                                      inputs: CommandField.structure([change]), outputSchema: ack) { args in
            try await sync.discardReplaced((args["change_id"] as? NSNumber)?.intValue ?? 0)
            return ["ok": true]
        }
    }

    // MARK: Screens on every computer

    private static func registerScreens(in store: StudioStore) {
        let account = CloudAccount.shared, screens = KnownScreens.shared
        let ack = CommandField.structure([CommandField("ok", "boolean", "The change was made.")])
        let screenID = CommandField("screen_id", "string", "A screen ID from list_screens.")
        let computerID = CommandField("computer_id", "string", "A computer ID from list_screens.")
        let name = CommandField("name", "string", "New name.")

        store.registerNativeAsyncTool(name: "list_screens", description: "List every computer signed in to the account and the screens it has reported, connected or not, with the outputs assigned to each, as the website's Computers page does. Assign an output with set_output_screen.",
                                      inputs: CommandField.structure([]), readOnly: true) { _ in
            if account.isSignedIn { try await screens.refresh() }
            return ["screens": screens.computers.flatMap { computer in computer.displays.map { screens.record($0, computer: computer) } },
                    "computers": screens.computers.map { ["computer_id": $0.id, "name": $0.name, "this_computer": $0.id == account.settings.computerID] }]
        }
        store.registerNativeAsyncTool(name: "rename_screen", description: "Name a screen, such as Center wall. Every computer and browser sees the name.",
                                      inputs: CommandField.structure([screenID, name]), outputSchema: ack) { args in
            try await screens.rename(displayID: args["screen_id"] as? String ?? "", name: args["name"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "forget_screen", description: "Forget a remembered screen. It comes back if its computer reports it connected again.",
                                      inputs: CommandField.structure([screenID]), outputSchema: ack) { args in
            try await screens.forget(displayID: args["screen_id"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "rename_cloud_computer", description: "Rename a computer signed in to the account.",
                                      inputs: CommandField.structure([computerID, name]), outputSchema: ack) { args in
            try await screens.rename(computerID: args["computer_id"] as? String ?? "", name: args["name"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "remove_cloud_computer", description: "Sign another computer out of the account, as Sign out beside it on the website does. It stops syncing at once and keeps its own copy. An owner can sign out anyone's; others only their own.",
                                      inputs: CommandField.structure([computerID]), outputSchema: ack) { args in
            guard args["computer_id"] as? String != account.settings.computerID else { throw StudioError("Use sign_out_of_cloud for this computer.") }
            try await screens.remove(computerID: args["computer_id"] as? String ?? "")
            return ["ok": true]
        }
    }
}
