#import "CertificateP12.h"
#import <stdlib.h>

// OpenSSL 3 is already linked into Freeside for zsign. Only these few symbols are needed,
// so the declarations stay local and do not depend on OpenSSL headers being installed.
typedef struct bio_st BIO;
typedef struct x509_st X509;
typedef struct evp_pkey_st EVP_PKEY;
typedef struct pkcs12_st PKCS12;

extern BIO *BIO_new_mem_buf(const void *buf, int len);
extern int BIO_free(BIO *bio);
extern X509 *PEM_read_bio_X509(BIO *bio, X509 **x, void *callback, void *userData);
extern EVP_PKEY *PEM_read_bio_PrivateKey(BIO *bio, EVP_PKEY **x, void *callback, void *userData);
extern PKCS12 *PKCS12_create(const char *passphrase, const char *name, EVP_PKEY *key, X509 *cert, void *chain,
                             int keyNid, int certNid, int iterations, int macIterations, int keyType);
extern int i2d_PKCS12(const PKCS12 *p12, unsigned char **out);
extern void PKCS12_free(PKCS12 *p12);
extern void X509_free(X509 *cert);
extern void EVP_PKEY_free(EVP_PKEY *key);

NSData * _Nullable FPCreateP12(NSData *certPEM, NSData *keyPEM, NSString *password) {
    if (certPEM.length == 0 || keyPEM.length == 0 || password.length == 0) return nil;

    BIO *certBio = BIO_new_mem_buf(certPEM.bytes, (int)certPEM.length);
    BIO *keyBio = BIO_new_mem_buf(keyPEM.bytes, (int)keyPEM.length);
    X509 *cert = certBio ? PEM_read_bio_X509(certBio, NULL, NULL, NULL) : NULL;
    EVP_PKEY *key = keyBio ? PEM_read_bio_PrivateKey(keyBio, NULL, NULL, NULL) : NULL;
    if (certBio) BIO_free(certBio);
    if (keyBio) BIO_free(keyBio);
    if (!cert || !key) {
        if (cert) X509_free(cert);
        if (key) EVP_PKEY_free(key);
        return nil;
    }

    PKCS12 *p12 = PKCS12_create(password.UTF8String, "Freeside", key, cert, NULL, 0, 0, 0, 0, 0);
    X509_free(cert);
    EVP_PKEY_free(key);
    if (!p12) return nil;

    int length = i2d_PKCS12(p12, NULL);
    if (length <= 0) {
        PKCS12_free(p12);
        return nil;
    }
    unsigned char *buffer = malloc((size_t)length);
    if (!buffer) {
        PKCS12_free(p12);
        return nil;
    }
    unsigned char *cursor = buffer;
    int wrote = i2d_PKCS12(p12, &cursor);
    PKCS12_free(p12);
    if (wrote != length) {
        free(buffer);
        return nil;
    }
    return [NSData dataWithBytesNoCopy:buffer length:(NSUInteger)length freeWhenDone:YES];
}
