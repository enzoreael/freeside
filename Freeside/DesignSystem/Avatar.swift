import SwiftUI

/// Who is signed in: the initials on our steel gradient, as in the logo. Signed out it is a quiet person.
/// There is no photo. Apple does not hand one out, and the user does not want to pick one here.
struct Avatar: View {
    var size: CGFloat = 48
    private let account = AppleAccount.shared

    var body: some View {
        Group {
            if account.isSignedIn {
                Text(account.initials)
                    .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(Palette.ink)
                    .frame(width: size, height: size)
                    .background { Steel().clipShape(.circle) }
                    // The gradient begins almost black, so the rim keeps it a circle on the black page.
                    .overlay { Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.8) }
                    .transition(.blurReplace)
            } else {
                Icon("account", size: size).foregroundStyle(Palette.quiet)
            }
        }
        .accessibilityHidden(true)
    }
}
