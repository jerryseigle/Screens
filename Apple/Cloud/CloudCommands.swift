import Foundation
#if os(macOS)
import AppKit
#endif

/// Commands for the church's cloud setup: Cloudflare sign-in, the cloud services, workspaces and their sync,
/// devices, remote control (Settings › Remote Control) and the church's displays. Settings › Cloud and the workspace switcher run these same
/// commands, so a chatbot can do everything a person can there.
@MainActor
enum CloudCommands {
    static func register(in store: StudioStore) {
        let cloud = ScreensCloud.shared
        let setup = CloudflareSetup.shared
        let sync = WorkspaceSync.shared
        let displays = KnownScreens.shared
        let ack = CommandField.structure([CommandField("ok", "boolean", "The change was made.")])
        let none = CommandField.structure([])
        let workspaceID = CommandField("workspace_id", "string", "A workspace ID from list_workspaces.")
        let displayID = CommandField("screen_id", "string", "A screen ID from list_screens.")
        let computerID = CommandField("computer_id", "string", "A computer ID from list_screens.")
        func status() -> JSONRecord { cloud.statusRecord }
        CloudMedia.register(in: store)

        store.registerNativeTool(name: "get_cloud_status", description: "Read everything Settings › Cloud shows: the Cloudflare sign-in and account, the setup checklist (setup_steps, each done, working, failed or waiting, and setup_finished), the cloud services' address and version, whether an update is available, this computer's name, the open workspace, sync state, unsent changes, remote control (whether Screens Web may run this Mac), any problem, services_in_other_account when the signed-in account doesn't hold this computer's cloud services, moving_workspace while a workspace is being moved to another Cloudflare account, and media (the same as get_cloud_media_status).",
                                 inputs: none, readOnly: true) { _ in status() }
        store.registerNativeTool(name: "dismiss_cloud_problem", description: "Close the alert Settings › Cloud shows when a cloud action fails, as its OK button does. get_cloud_status reports the alert as problem_title and problem.",
                                 inputs: none, outputSchema: ack) { _ in
            cloud.dismissProblem()
            return ["ok": true]
        }

        // MARK: Cloudflare and the cloud services

        store.registerNativeAsyncTool(name: "sign_in_to_cloudflare", description: "Open Cloudflare's sign-in page so the church can approve Screens. Approving stays the operator's choice on Cloudflare's own page. When the sign-in has one account and this computer is not set up yet, it goes straight on to set_up_cloud_services; with several accounts, choose one with set_cloudflare_account, then run set_up_cloud_services. When this computer is already set up with cloud services in a different Cloudflare account, it moves to the new account: Set Up runs there and the open workspace is made again there from this computer's library.",
                                      inputs: none) { _ in
            try await setup.signInWithOAuth()
            try await setup.setUpIfReady()
            return status()
        }
        store.registerNativeAsyncTool(name: "set_cloudflare_api_token", description: "Sign in to Cloudflare with an API token made from the Edit Cloudflare Workers template, instead of the sign-in page. The token is stored in the Keychain and never returned. Like sign_in_to_cloudflare, it goes straight on to set up the cloud services when there is one account.",
                                      inputs: CommandField.structure([CommandField("token", "string", "The Cloudflare API token.")])) { args in
            try await setup.signIn(apiToken: args["token"] as? String ?? "")
            try await setup.setUpIfReady()
            return status()
        }
        store.registerNativeAsyncTool(name: "sign_out_of_cloudflare", description: "Sign out of Cloudflare on this computer, as Sign Out does before setup finishes. A computer in the church's cloud also leaves it, as leave_cloud does (ask first with set_cloud_page prompt leave): it stops syncing and goes back to its own library, while the cloud services and every other computer carry on. A sign-in that merely expired (cloudflare_sign_in_ended) doesn't need this: syncing carries on, and set_up_cloud_services, update_cloud_services and turn_on_cloud_media open Cloudflare's sign-in themselves when they need it.",
                                      inputs: none, outputSchema: ack) { _ in
            if cloud.isJoined { await cloud.leave() }
            setup.signOut()
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "list_cloudflare_accounts", description: "List the Cloudflare accounts this sign-in can use, and which one is chosen.",
                                      inputs: none, readOnly: true) { _ in
            let accounts = cloud.isSignedInToCloudflare ? try await setup.accounts() : []
            return ["accounts": accounts.map { ["account_id": $0.id, "name": $0.name, "chosen": $0.id == cloud.settings.accountID] }]
        }
        store.registerNativeAsyncTool(name: "set_cloudflare_account", description: "Choose the Cloudflare account that holds the cloud services, when the sign-in can see more than one. Like signing in, it sets up the cloud services there, or moves this computer's setup there when it is in a different account.",
                                      inputs: CommandField.structure([CommandField("account_id", "string", "An account ID from list_cloudflare_accounts.")]), outputSchema: ack) { args in
            try await setup.chooseAccount(args["account_id"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "set_up_cloud_services", description: "Create the cloud services in the chosen Cloudflare account, or pick up the ones already there, then join this computer as an owner, as Set Up and Try Again do. Safe to run again; it never makes a second copy. get_cloud_status reports each step in setup_steps while it runs, and setup_failed_step names the step a failed setup stopped at.",
                                      inputs: none) { _ in
            try await setup.setUp()
            return status()
        }
        store.registerNativeAsyncTool(name: "check_cloud_setup", description: "Check whether the chosen Cloudflare account already holds the cloud services, as Settings › Cloud does when it opens, and return get_cloud_status with services_in_account and setup_steps. On a computer already set up, it instead reports services_in_other_account: true when the chosen account doesn't hold this computer's cloud services. It also notes a sign-in that expired (cloudflare_sign_in_ended), which the page never shows: the actions that need Cloudflare sign in again themselves.",
                                      inputs: none, readOnly: true) { _ in
            setup.noteIfSignInEnded()
            if !cloud.cloudflareSignInEnded { await setup.checkSetup() }
            return status()
        }
        store.registerNativeAsyncTool(name: "update_cloud_services", description: "Upload the cloud services this version of Screens carries. Every workspace, device and setting is kept.",
                                      inputs: none) { _ in
            try await setup.updateServices()
            return status()
        }

        // MARK: Joining

        store.registerNativeAsyncTool(name: "create_join_code", description: "Make a code another computer or a browser uses to join the church's cloud setup. It works once and lasts 15 minutes. Only a computer signed in to Cloudflare can make one.",
                                      inputs: none, outputSchema: CommandField.structure([
                                        CommandField("code", "string", "The code, such as ABC-123."), CommandField("expires_at", "string", "When it stops working."),
                                        CommandField("join_link", "string", "A link that opens Screens Web with the code filled in."), CommandField("address", "string", "The cloud address to enter on another computer.")
                                      ])) { _ in try await cloud.makeJoinCode() }
        store.registerNativeAsyncTool(name: "join_cloud", description: "Join this computer to the church's cloud setup with the address and code from Invite a device, as Join does. A join link can be given as the address alone. Joining empties the Join fields in Settings › Cloud.",
                                      inputs: CommandField.structure([CommandField("address", "string", "The cloud address or join link."),
                                                                      CommandField("code", "string", "The join code.", required: false)])) { args in
            try await cloud.join(address: args["address"] as? String ?? "", code: args["code"] as? String ?? "")
            ScreenChoices.shared.clearCloudJoin()
            return status()
        }
        store.registerNativeTool(name: "copy_join_link", description: "Copy the invite link from Invite a Device to this Mac's clipboard, as Copy Link does, so it can be sent to a volunteer. The link carries the address and the code, works once and expires with the code.",
                                 inputs: none, outputSchema: CommandField.structure([CommandField("join_link", "string", "The link copied.")])) { _ in
            guard let invite = cloud.joinCode, invite.expires > Date() else { throw StudioError("Press Invite a Device first. Each link works once, for 15 minutes.") }
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(invite.link, forType: .string)
            #endif
            return ["join_link": invite.link]
        }
        store.registerNativeTool(name: "copy_cloud_address", description: "Copy the cloud services' address to this Mac's clipboard, as Copy beside Running does. get_cloud_status reports it as address.",
                                 inputs: none, outputSchema: CommandField.structure([CommandField("address", "string", "The address copied.")])) { _ in
            guard let address = cloud.settings.address else { throw StudioError("Set up the cloud services first.") }
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(address, forType: .string)
            #endif
            return ["address": address]
        }
        store.registerNativeTool(name: "open_cloud_in_browser", description: "Open Screens Web, the browser version, at the cloud services' address in this Mac's web browser, as Open Screens Web does.",
                                 inputs: none, outputSchema: CommandField.structure([CommandField("address", "string", "The address opened.")])) { _ in
            guard let address = cloud.settings.address, let url = URL(string: address) else { throw StudioError("Set up the cloud services first.") }
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #endif
            return ["address": address]
        }
        store.registerNativeAsyncTool(name: "leave_cloud", description: "Remove this computer from the church's cloud setup, as the button beside the status in Settings › Cloud does after its confirmation (set_cloud_page prompt leave): Sign Out… on a Mac with the church's Cloudflare login, Leave… on one that joined with an invite. The library stays on this computer as it is, the Cloudflare sign-in is forgotten, and every other computer keeps syncing. A computer with the church's Cloudflare login joins again by signing in; others need a new invite.",
                                      inputs: none, outputSchema: ack) { _ in
            await cloud.leave()
            setup.signOut()
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "list_cloud_devices", description: "List the computers and browsers joined to the church's cloud setup.",
                                      inputs: none, readOnly: true) { _ in
            if cloud.isJoined { try await cloud.refreshDevices() }
            return ["devices": cloud.devices.map { ["device_id": $0.id, "name": $0.name, "kind": $0.kind, "owner": $0.owner,
                                                    "last_seen": $0.lastSeen ?? "", "this_computer": $0.id == cloud.settings.deviceID] }]
        }
        store.registerNativeAsyncTool(name: "remove_cloud_device", description: "Remove a computer or browser from the church's cloud setup. It stops syncing at once and needs a new code to join again.",
                                      inputs: CommandField.structure([CommandField("device_id", "string", "A device ID from list_cloud_devices.")]), outputSchema: ack) { args in
            try await cloud.removeDevice(args["device_id"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "set_computer_name", description: "Rename this computer as the church's cloud setup and its displays list show it.",
                                      inputs: CommandField.structure([CommandField("name", "string", "The new name, such as Booth Mac.")]), outputSchema: ack) { args in
            try await cloud.renameComputer(args["name"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeTool(name: "set_remote_control", description: "Let Screens Web, the browser version served by Screens Cloud, run this computer's service from anywhere: browsers in the open workspace see what is live and can take slides, step and clear layers. Off until the operator turns it on. It is the Let Screens Web run this Mac switch in Settings › Remote Control.",
                                 inputs: CommandField.structure([CommandField("enabled", "boolean", "Let Screens Web run this Mac.")]), outputSchema: ack) { args in
            cloud.update { $0.remoteControl = args["enabled"] as? Bool ?? false }
            sync.reconnect()
            return ["ok": true]
        }

        // MARK: Workspaces

        let workspaceSchema = CommandField.structure([workspaceID, CommandField("name", "string", "Workspace name."), CommandField("open", "boolean", "Open on this computer.")])
        store.registerNativeAsyncTool(name: "list_workspaces", description: "List the church's workspaces and which one is open here. Workspace this_mac is this computer's own library, which never syncs.",
                                      inputs: none, outputSchema: CommandField.structure([CommandField("workspaces", "array", "Workspaces.", items: workspaceSchema)]), readOnly: true) { _ in
            if cloud.isJoined { try await cloud.refreshWorkspaces() }
            let rows = cloud.workspaces.map { ["workspace_id": $0.id, "name": $0.name, "open": $0.id == cloud.settings.workspaceID] as JSONRecord }
            return ["workspaces": [["workspace_id": "this_mac", "name": "This Mac only", "open": cloud.settings.workspaceID == nil] as JSONRecord] + rows]
        }
        store.registerNativeAsyncTool(name: "create_workspace", description: "Create a named workspace and open it here. It starts as a copy of the library open now, or empty with one blank service. Every computer and browser in the setup can open it.",
                                      inputs: CommandField.structure([CommandField("name", "string", "Workspace name, such as Sunday Service."),
                                                                      CommandField("start_from", "string", "What it starts with. Defaults to this_library.", required: false, choices: ["this_library", "empty"])])) { args in
            let workspace = try await cloud.createWorkspace(name: args["name"] as? String ?? "", copyLibrary: (args["start_from"] as? String ?? "this_library") == "this_library")
            return ["workspace_id": workspace.id, "name": workspace.name]
        }
        store.registerNativeAsyncTool(name: "open_workspace", description: "Open a workspace on this computer. Unsent edits go out first, and what is live on each display stays live. Use this_mac for this computer's own library.",
                                      inputs: CommandField.structure([workspaceID]), outputSchema: ack) { args in
            let id = args["workspace_id"] as? String ?? ""
            if id == "this_mac" { try await sync.switchTo(workspaceID: nil, startingWith: .saved) }
            else {
                if !cloud.workspaces.contains(where: { $0.id == id }) { try await cloud.refreshWorkspaces() }
                guard cloud.workspaces.contains(where: { $0.id == id }) else { throw StudioError("Choose a workspace from list_workspaces.") }
                try await sync.switchTo(workspaceID: id, startingWith: .saved)
            }
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "rename_workspace", description: "Rename a workspace for every computer and browser.",
                                      inputs: CommandField.structure([workspaceID, CommandField("name", "string", "New name.")]), outputSchema: ack) { args in
            try await cloud.renameWorkspace(args["workspace_id"] as? String ?? "", name: args["name"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "delete_workspace", description: "Delete a workspace and everything in it for every computer and browser. This cannot be undone; computers keep their own copy of the library they had open.",
                                      inputs: CommandField.structure([workspaceID]), outputSchema: ack) { args in
            try await cloud.deleteWorkspace(args["workspace_id"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "sync_now", description: "Send unsent edits and take in edits from other computers now.",
                                      inputs: none) { _ in
            await sync.sync()
            return status()
        }
        store.registerNativeTool(name: "set_sync_paused", description: "Pause or resume syncing on this computer. While paused, edits stay here and go out when syncing resumes.",
                                 inputs: CommandField.structure([CommandField("paused", "boolean", "Pause syncing.")]), outputSchema: ack) { args in
            sync.setPaused(args["paused"] as? Bool ?? false)
            return ["ok": true]
        }
        let replacedSchema = CommandField.structure([
            CommandField("change_id", "integer", "Replaced change ID."), CommandField("record", "string", "What it changed, such as service:ID."),
            CommandField("edited_by", "string", "Who made it."), CommandField("replaced_by", "string", "Whose edit replaced it."),
            CommandField("edited_at", "string", "When it was made."), CommandField("deleted", "boolean", "It removed the item.")
        ])
        store.registerNativeAsyncTool(name: "list_replaced_changes", description: "List edits that a more recent edit to the same thing replaced, newest first, so one can be brought back.",
                                      inputs: none, outputSchema: CommandField.structure([CommandField("changes", "array", "Replaced changes.", items: replacedSchema)]), readOnly: true) { _ in
            if cloud.isJoined { try await sync.refreshReplaced() }
            return ["changes": sync.replaced.map(CloudCommands.replacedRow)]
        }
        store.registerNativeAsyncTool(name: "restore_replaced_change", description: "Bring back a replaced edit. It becomes the newest edit on every computer.",
                                      inputs: CommandField.structure([CommandField("change_id", "integer", "A change ID from list_replaced_changes.")]), outputSchema: ack) { args in
            try await sync.restoreReplaced((args["change_id"] as? NSNumber)?.intValue ?? 0)
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "discard_replaced_change", description: "Remove a replaced edit from the list without bringing it back.",
                                      inputs: CommandField.structure([CommandField("change_id", "integer", "A change ID from list_replaced_changes.")]), outputSchema: ack) { args in
            try await sync.discardReplaced((args["change_id"] as? NSNumber)?.intValue ?? 0)
            return ["ok": true]
        }

        // MARK: Screens on your computers

        store.registerNativeAsyncTool(name: "list_screens", description: "List every computer in the church's cloud setup and the screens it has reported, connected or not, with the outputs assigned to each. Assign an output with set_output_screen.",
                                      inputs: none, readOnly: true) { _ in
            if cloud.isJoined { try await displays.refresh() }
            return ["screens": displays.computers.flatMap { computer in computer.displays.map { displays.record($0, computer: computer) } },
                    "computers": displays.computers.map { ["computer_id": $0.id, "name": $0.name, "this_computer": $0.id == cloud.settings.computerID] }]
        }
        store.registerNativeAsyncTool(name: "rename_screen", description: "Name a screen, such as Center wall. Every computer and browser sees the name.",
                                      inputs: CommandField.structure([displayID, CommandField("name", "string", "New name.")]), outputSchema: ack) { args in
            try await displays.rename(displayID: args["screen_id"] as? String ?? "", name: args["name"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "forget_screen", description: "Forget a remembered display. It comes back if its computer reports it connected again.",
                                      inputs: CommandField.structure([displayID]), outputSchema: ack) { args in
            try await displays.forget(displayID: args["screen_id"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "rename_cloud_computer", description: "Rename a computer in the list of screens.",
                                      inputs: CommandField.structure([computerID, CommandField("name", "string", "New name.")]), outputSchema: ack) { args in
            try await displays.rename(computerID: args["computer_id"] as? String ?? "", name: args["name"] as? String ?? "")
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "remove_cloud_computer", description: "Remove a computer and its remembered screens from the list of screens.",
                                      inputs: CommandField.structure([computerID]), outputSchema: ack) { args in
            try await displays.remove(computerID: args["computer_id"] as? String ?? "")
            return ["ok": true]
        }
    }

    static func replacedRow(_ entry: JSONRecord) -> JSONRecord {
        let edited = ((entry["edited_at"] as? NSNumber)?.doubleValue ?? 0) / 1000
        return ["change_id": (entry["id"] as? NSNumber)?.intValue ?? 0, "record": entry["key"] as? String ?? "",
                "edited_by": entry["edited_by"] as? String ?? "", "replaced_by": entry["replaced_by"] as? String ?? "",
                "edited_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: edited)), "deleted": entry["deleted"] as? Bool ?? false]
    }
}
