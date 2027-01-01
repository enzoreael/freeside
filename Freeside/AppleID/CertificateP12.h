#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Builds a password-protected PKCS#12 file from a PEM certificate and its PEM private key.
/// Returns nil when either PEM cannot be read or OpenSSL cannot create the archive.
FOUNDATION_EXPORT NSData * _Nullable FPCreateP12(NSData *certPEM, NSData *keyPEM, NSString *password);

NS_ASSUME_NONNULL_END
