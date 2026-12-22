import AppKit
import SwiftUI

/// The GitHub sign-in sheet (spec "Sign-in"): the device flow's code, a button
/// that copies it and opens GitHub, and the wait for the user to allow the sign-in.
struct SignInSheet: View {
    let model: AppModel

    private var state: SignInState? { model.signIn }

    /// The line under the button: the wait, or why the sign-in stopped.
    private var problem: String? {
        switch state?.phase {
        case .expired: L10n.gitHubCodeExpired
        case .denied: L10n.gitHubDenied
        case .unreachable: L10n.gitHubUnreachable
        case .requesting, .waiting, nil: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sheetGroup) {
            Text(L10n.gitHubSignInTitle)
                .font(Theme.Typography.sheetTitle)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.gitHubSignInBody)
                .fixedSize(horizontal: false, vertical: true)
            Text(state?.code?.userCode ?? " ")
                .font(.system(.title, design: .monospaced))
                .textSelection(.enabled)
            if let problem {
                Text(problem)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: Theme.Spacing.formRow) {
                    ProgressView().controlSize(.small)
                    Text(L10n.gitHubWaiting).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                FocusableButton(L10n.cancel, action: model.cancelSignIn)
                    .keyboardShortcut(.cancelAction)
                if problem == nil {
                    FocusableButton(L10n.gitHubCopyAndOpen, action: copyAndOpen)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(state?.code == nil)
                } else {
                    FocusableButton(L10n.tryAgain, action: model.presentSignIn)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(Theme.Spacing.sheet)
        .frame(width: Theme.Size.panelTextWidth)
    }

    private func copyAndOpen() {
        guard let code = state?.code else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code.userCode, forType: .string)
        NSWorkspace.shared.open(code.verificationURI)
    }
}

/// The bottom of the sidebar (spec "Sidebar"): Sign in to GitHub, or the
/// signed-in user, whose popover has Settings and Log Out.
struct AccountRow: View {
    let model: AppModel
    @State private var showsPopover = false

    var body: some View {
        if let user = model.gitHubUser {
            SidebarFooterButton(symbol: .account, title: user.displayName, avatar: user.avatarURL) {
                showsPopover.toggle()
            }
            .popover(isPresented: $showsPopover, arrowEdge: .top) {
                AccountPopover(user: user, model: model) { showsPopover = false }
            }
        } else {
            SidebarFooterButton(symbol: .account, title: L10n.gitHubSignIn, action: model.presentSignIn)
        }
    }
}

/// The profile name, the login, then Settings… and Log Out.
private struct AccountPopover: View {
    let user: GitHubUser
    let model: AppModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(user.displayName).font(Theme.Typography.rowTitle)
                Text(user.login).foregroundStyle(.secondary)
            }
            .padding(Theme.Spacing.row)
            Divider()
            item(L10n.settingsMenu) {
                close()
                // After the popover closes, so the sheet does not open over it.
                DispatchQueue.main.async { model.presentSettings() }
            }
            item(L10n.gitHubSignOut) {
                close()
                model.signOut()
            }
        }
        .padding(Theme.Spacing.s)
        .frame(width: Theme.Size.sidebarWidth)
    }

    private func item(_ title: String, action: @escaping () -> Void) -> some View {
        FocusableButton(focusShape: RoundedRectangle(cornerRadius: Theme.Radius.row), action: action) {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.row)
        }
        .buttonStyle(HoverButtonStyle(fills: true, cornerRadius: Theme.Radius.row))
    }
}
