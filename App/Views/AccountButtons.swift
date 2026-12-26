import SafariServices
import SwiftUI

/// The privacy policy, on top of TAOS: closing it comes straight back.
struct PrivacyPolicyButton: View {
    let title: String
    @State private var showing = false

    var body: some View {
        Button(title) { showing = true }
            .accessibilityIdentifier("privacy")
            .sheet(isPresented: $showing) { SafariPage(url: TaosConfig.privacyURL).ignoresSafeArea() }
    }
}

/// Signing out needs an emailed code to undo, so it asks first.
struct SignOutButton: View {
    @EnvironmentObject private var auth: AuthManager
    @State private var confirming = false

    var body: some View {
        Button(L("settings.sign_out"), role: .destructive) { confirming = true }
            .accessibilityIdentifier("signOut")
            .alert(L("signout.confirm_title"), isPresented: $confirming) {
                Button(L("settings.sign_out"), role: .destructive) { Task { await auth.signOut() } }
                Button(L("delete.cancel"), role: .cancel) {}
            } message: { Text(L("signout.confirm_message")) }
    }
}

private struct SafariPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ page: SFSafariViewController, context: Context) {}
}
