import SwiftUI
import SnaplyAgent

/// A complete Snaply integration in one file.
///
/// The screen is deliberately plain — a fake order with a failed payment, which is the situation
/// someone actually contacts support about. What matters is `Snaply.on`, `Snaply.configure`,
/// `Snaply.showSupportCode`, and the one `.snaplyRedact()` on the card field. The buttons under
/// the order each call one more part of the SDK.

/// Replace with your own key from the Snaply console (Products → your product → API key).
///
/// It is not a secret. It identifies the workspace, ships inside every copy of your app, and is
/// checked server-side against your product's allowed bundle id — so a copy lifted from your binary
/// is useless from another app. Committing it is fine.
private let snaplyKey = "snap_live_REPLACE_WITH_YOUR_KEY"

@main
struct SnaplyExampleApp: App {
    @StateObject private var model = SupportModel()

    var body: some Scene {
        WindowGroup { CheckoutView(model: model) }
    }
}

@MainActor
final class SupportModel: ObservableObject {
    @Published var status = "Connecting…"
    @Published var unread = 0
    private var language = "en"
    /// A UIKit view, so the example can read and set `isSnaplyRedacted` on it.
    let note: UILabel = {
        let label = UILabel()
        label.text = "Courier note: ring twice"
        label.snaplyRedact(label: "NOTE")
        return label
    }()

    /// Once, when the app starts. Not from a screen's `onAppear` or `viewWillAppear`: those run again each
    /// time a full-screen screen over them closes, and a second `configure` ends the session and starts a new one.
    init() {
        // 1. Listen BEFORE configuring. A support request can arrive as soon as the device
        //    registers, and callbacks attached afterwards would miss it. All of them are optional.
        Snaply.on(SnaplyCallbacks(
            onRequestShown: { [weak self] in self?.say("Support asked to see your screen…") },
            onAllowed: { [weak self] _ in self?.say("Screenshot shared ✓") },
            onDenied: { [weak self] in self?.say("You declined the request.") },
            onExpired: { [weak self] in self?.say("The request expired.") },
            onError: { [weak self] error in self?.say("Snaply error: \(Self.describe(error))") },
            onRemoteControl: { [weak self] active in self?.say(active ? "Support is controlling this app." : "Remote control ended.") },
            onLiveEnded: { [weak self] _ in self?.say("Live session ended.") },
            onLiveView: { [weak self] active in self?.say(active ? "Support is watching this screen live." : "Live view ended.") }
        ))

        // The Messages badge: called with the unread count once it is known, then at each change.
        Snaply.onMessagesUnread = { [weak self] count in
            Task { @MainActor in self?.unread = count }
        }
        Snaply.messages.tintColor = .systemIndigo

        // How every hidden area looks. Set it once, before the first capture.
        Snaply.setRedactionStyle(SnaplyRedaction(color: .darkGray, label: "HIDDEN", labelColor: .white))

        // 2. Register. `user` is optional — without it the device stays anonymous and support finds
        //    it by the support code. If they sign in later, call Snaply.identify (see `signIn`)
        //    and Snaply.reset() on sign-out.
        Snaply.configure(
            key: snaplyKey,
            user: SnaplyUser(id: "usr_20481", name: "Maya Kowalski"),
            collectVendorId: true,   // false = do not send the IDFV; see the README
            language: "en"           // the SDK ships "en", "hy" and "ru"
        ) { [weak self] error in
            guard let self else { return }
            if let error {
                // Worth handling rather than swallowing: `invalid_key` means the placeholder above
                // is still there, and `origin_mismatch` means this app's bundle id is not on the
                // product's allowed list.
                self.say("Could not connect: \(Self.describe(error))")
            } else {
                self.say("Connected — this device is now visible in the console.")
            }
        }
    }

    func signIn() {
        // `identitySignature` is made by YOUR server — a hex HMAC with the workspace's server key —
        // and handed to the app after sign-in. The key never goes into the app, so it stays nil here.
        let signature: String? = nil
        Snaply.identify(id: "usr_20481", name: "Maya Kowalski", phone: "+14155550142", identitySignature: signature)
        say("Signed in as Maya.")
    }

    func signOut() {
        Snaply.reset()
        say("Signed out.")
    }

    func switchLanguage() {
        language = language == "en" ? "ru" : "en"
        Snaply.setLanguage(language)
        say("Language: \(language)")
    }

    func readLiveState() {
        say("Live view: \(Snaply.isLiveViewActive), remote control: \(Snaply.isRemoteControlActive)")
    }

    func readSupportCode() {
        say("Support code: \(Snaply.supportCode() ?? "not ready yet")")
    }

    func toggleNoteHidden() {
        note.isSnaplyRedacted.toggle()
        say("Courier note hidden: \(note.isSnaplyRedacted)")
    }

    func stop() {
        Snaply.stop()   // ends the session; only a new `configure` at the next app start brings it back
        say("Snaply stopped.")
    }

    /// A `SnaplyError` carries the server's `code` and HTTP `status`; anything else is a plain error.
    private static func describe(_ error: Error) -> String {
        guard let error = error as? SnaplyError else { return error.localizedDescription }
        return "\(error.code) (\(error.status)) — \(error.message)"
    }

    private func say(_ message: String) {
        Task { @MainActor in self.status = message }
    }
}

/// Messages placed by the app: the SDK gives a plain screen, the app's navigation pushes it.
struct MessagesScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { Snaply.messagesViewController() }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

struct HiddenNote: UIViewRepresentable {
    let label: UILabel
    func makeUIView(context: Context) -> UILabel { label }
    func updateUIView(_ view: UILabel, context: Context) {}
}

struct CheckoutView: View {
    @ObservedObject var model: SupportModel
    @State private var card = "4242 4242 4242 4242"
    @State private var address = "12 Rue des Lilas, Paris"

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Acme Delivery").font(.title2.bold())
                    Text("Order #8412 · Margherita pizza · 2")
                        .font(.footnote).foregroundStyle(.secondary)

                    // The one line that matters most in this file.
                    //
                    // The SDK redacts SECURE text fields automatically and nothing else. A card number is
                    // not a secure field, so without .snaplyRedact() it is captured in full. Mark anything
                    // a support agent should not read — card numbers, addresses, medical notes, another
                    // customer's data on screen.
                    //
                    // The box is painted on the device BEFORE the image is encoded, so the real pixels
                    // never leave the phone. It is not a server-side blur that could be undone.
                    Text("Card number").font(.caption).foregroundStyle(.secondary)
                    TextField("Card number", text: $card)
                        .textFieldStyle(.roundedBorder)
                        .snaplyRedact()

                    Text("Delivery address").font(.caption).foregroundStyle(.secondary)
                    TextField("Address", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .snaplyRedact(label: "HIDDEN")

                    HiddenNote(label: model.note)

                    Text("Payment failed — card declined (402)")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

                    // 3. What the person reads out to an agent so support can find this device.
                    Button("Show support code") { Snaply.showSupportCode() }
                        .buttonStyle(.borderedProminent)

                    Group {
                        Button("Read support code", action: model.readSupportCode)
                        Button("Is support watching or driving?", action: model.readLiveState)
                        Button("Toggle hiding the courier note", action: model.toggleNoteHidden)
                        Button("Sign in", action: model.signIn)
                        Button("Sign out", action: model.signOut)
                        Button("Change SDK language", action: model.switchLanguage)
                        Button("Stop Snaply", role: .destructive, action: model.stop)
                    }
                    .buttonStyle(.bordered)

                    // Messages two ways: the SDK opens it over the app, or the app pushes the screen.
                    Button("Contact us (\(model.unread) unread)") { Snaply.openMessages() }
                        .buttonStyle(.bordered)
                    NavigationLink("Messages, pushed by the app") { MessagesScreen() }

                    Text(model.status).font(.caption2).foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(.stack)
    }
}
