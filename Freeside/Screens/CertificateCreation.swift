import SwiftUI

/// Creates a development certificate for the signed-in Apple ID directly on the iPhone.
/// Works with a free Apple ID and never revokes an existing certificate.
struct CertificateCreationSheet: View {
    var onDone: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        RunView(plan: RunPlan(
            art: nil,
            app: nil,
            command: "create certificate",
            steps: [
                .init(title: "Making a private key", icon: "key"),
                .init(title: "Asking Apple for a certificate", icon: "apple"),
                .init(title: "Saving the certificate", icon: "verified")
            ],
            weakStep: 1,
            running: "Creating a certificate",
            line: "With your Apple ID",
            hint: "Keep Freeside open until it's done",
            done: "Certificate ready",
            doneLine: "You can create a profile for an app now",
            failed: "Couldn't create the certificate",
            work: Samples.isOn ? nil : { step in
                try await AppleAccount.shared.makeCertificate { index in await step(index) }
            }
        ), fix: { fix in
            switch fix {
            case .terms:
                openURL(URL(string: "https://developer.apple.com/account/resources/certificates/list")!)
            case .account, .signIn:
                dismiss()
            default:
                break
            }
        }) { event in
            if event == .done { onDone() }
        }
    }
}
