#include "bundle.h"
#include "common/archive.h"
#include "common/fs.h"
#include "common/log.h"
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>
#include <unistd.h>
#include <sys/stat.h>
#include <cstdint>

using namespace std;

static void fix_bundle_modes(const string& root) {
    ZFile::EnumFolder(root.c_str(), true, NULL, [&](bool bFolder, const string& path) {
        if (bFolder) {
            chmod(path.c_str(), 0755);
            return false;
        }
        unsigned char magic[4] = {0};
        FILE* fp = fopen(path.c_str(), "rb");
        if (fp) { fread(magic, 1, 4, fp); fclose(fp); }
        bool isMachO = (memcmp(magic, "\xcf\xfa\xed\xfe", 4) == 0) ||
                       (memcmp(magic, "\xce\xfa\xed\xfe", 4) == 0) ||
                       (memcmp(magic, "\xca\xfe\xba\xbe", 4) == 0) ||
                       (memcmp(magic, "\xbe\xba\xfe\xca", 4) == 0) ||
                       (memcmp(magic, "\xca\xfe\xba\xbf", 4) == 0) ||
                       (memcmp(magic, "\xbf\xba\xfe\xca", 4) == 0);
        chmod(path.c_str(), isMachO ? 0755 : 0644);
        return false;
    });
}

// Signs an IPA for Freeside. Empty strings keep what the app came with.
//
//   displayName / bundleId / bundleVersion  Info.plist overrides before signing
//   iconFile                  square PNG that replaces every app icon file
//   dylibPaths                .dylib files to copy into the app and load with
//                             LC_LOAD_DYLIB (injected into extensions too)
//   removeExtensions          drop PlugIns/Extensions
//   removeWatchApps           drop Watch/WatchKit apps
//   shareFiles                enable Files app visibility
//   allowOlder                lower MinimumOSVersion
//   removeSupportedDevices    drop UISupportedDevices from Info.plist
extern "C" int np_zsign_sign_ipa_ex(const char *inIpa,
                                    const char *outIpa,
                                    const char *certFile,
                                    const char *keyFile,
                                    const char *provFile,
                                    const char *entFile,
                                    const char *password,
                                    const char *tempDir,
                                    const char *displayName,
                                    const char *bundleId,
                                    const char *bundleVersion,
                                    const char *iconFile,
                                    const char *const *dylibPaths,
                                    int dylibCount,
                                    int removeExtensions,
                                    int removeWatchApps,
                                    int shareFiles,
                                    int allowOlder,
                                    int removeSupportedDevices,
                                    char *errBuf,
                                    size_t errLen) {
    if (errBuf && errLen) errBuf[0] = 0;
    if (!inIpa || !outIpa || !provFile) {
        if (errBuf && errLen) snprintf(errBuf, errLen, "missing input/output/profile");
        return -101;
    }
    ZLog::SetLogLever(ZLog::E_INFO);
    string tmp = (tempDir && *tempDir) ? tempDir : "/tmp";
    ZFile::CreateFolder(tmp.c_str());
    string folder = tmp + "/zsign_folder";
    ZFile::RemoveFolder(folder.c_str());
    ZFile::CreateFolder(folder.c_str());
    if (!Zip::Extract(inIpa, folder.c_str())) {
        if (errBuf && errLen) snprintf(errBuf, errLen, "unzip failed");
        ZFile::RemoveFolder(folder.c_str());
        return -102;
    }

    ZSignAsset zsa;
    if (!zsa.Init(certFile ? certFile : "",
                  keyFile ? keyFile : "",
                  provFile,
                  entFile ? entFile : "",
                  password ? password : "",
                  false, true, false)) {
        if (errBuf && errLen) snprintf(errBuf, errLen, "ZSignAsset init failed");
        ZFile::RemoveFolder(folder.c_str());
        return -103;
    }

    ZBundle bundle;
    vector<string> inject;
    if (dylibPaths && dylibCount > 0) {
        for (int i = 0; i < dylibCount; i++) {
            if (dylibPaths[i] && *dylibPaths[i]) inject.push_back(dylibPaths[i]);
        }
    }
    bundle.m_bEnableDocuments = shareFiles != 0;
    bundle.m_bRemoveExtensions = removeExtensions != 0;
    bundle.m_bRemoveWatchApp = removeWatchApps != 0;
    bundle.m_bRemoveUISupportedDevices = removeSupportedDevices != 0;
    if (allowOlder) bundle.m_strMinVersion = "15.0";
    if (iconFile && *iconFile) bundle.m_strIconFile = iconFile;
    bundle.m_bInjectExtensions = !inject.empty();

    vector<string> none;
    bool signedOK = bundle.SignFolder(&zsa, folder,
                                      bundleId ? bundleId : "",
                                      bundleVersion ? bundleVersion : "",
                                      displayName ? displayName : "",
                                      inject, none,
                                      true, false, false, false);
    if (!signedOK) {
        if (errBuf && errLen) snprintf(errBuf, errLen, "SignFolder failed");
        ZFile::RemoveFolder(folder.c_str());
        return -104;
    }

    fix_bundle_modes(folder);
    size_t pos = bundle.m_strAppFolder.rfind("Payload");
    if (pos == string::npos || pos == 0) {
        if (errBuf && errLen) snprintf(errBuf, errLen, "Payload folder not found");
        ZFile::RemoveFolder(folder.c_str());
        return -105;
    }
    string base = bundle.m_strAppFolder.substr(0, pos - 1);
    unlink(outIpa);
    bool arcOK = Zip::Archive(base.c_str(), outIpa, 6);
    ZFile::RemoveFolder(folder.c_str());
    if (!arcOK) {
        if (errBuf && errLen) snprintf(errBuf, errLen, "zip archive failed");
        return -106;
    }
    return 0;
}

// Original entry point: plain re-sign with no install options.
extern "C" int np_zsign_sign_ipa(const char *inIpa,
                                 const char *outIpa,
                                 const char *certFile,
                                 const char *keyFile,
                                 const char *provFile,
                                 const char *entFile,
                                 const char *password,
                                 const char *tempDir,
                                 char *errBuf,
                                 size_t errLen) {
    return np_zsign_sign_ipa_ex(inIpa, outIpa, certFile, keyFile, provFile, entFile, password, tempDir,
                                "", "", "", "", NULL, 0, 0, 0, 0, 0, 0, errBuf, errLen);
}
