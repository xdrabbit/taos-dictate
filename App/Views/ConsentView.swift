import SwiftUI

/// Shown once after sign-in, before anything is recorded: where a dictation goes, and an explicit yes.
/// App Review 5.1.2(i): say plainly which outside AI receives personal data, and ask first.
struct ConsentView: View {
    @EnvironmentObject private var auth: AuthManager
    let onAgree: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("consent.title")).font(.largeTitle.bold())
                Text(L("consent.intro")).font(.title3)
                ForEach(["consent.dictate", "consent.read_aloud", "consent.server", "consent.notes", "consent.keyboard"], id: \.self) { key in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "circle.fill").font(.system(size: 6)).padding(.top, 8).foregroundStyle(Color.taosAccent)
                        Text(L(key))
                    }
                }
                Link(L("consent.policy"), destination: TaosConfig.privacyURL)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.taosAccent)
                Button(action: onAgree) {
                    Text(L("consent.agree")).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.taosAccent)
                .padding(.top, 8)
                Button(L("settings.sign_out"), role: .destructive) { Task { await auth.signOut() } }
                    .frame(maxWidth: .infinity)
            }
            .padding(24)
            .readableWidth()
        }
    }
}
