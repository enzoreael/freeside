//
//  Freeside-Bridging-Header.h
//  Freeside
//
//  C bridge for the Freeside Swift UI.
//

@import UIKit;
#import <Foundation/Foundation.h>

#import "kexploit/krw_bridge.h"
#import "kexploit/offsets.h"
#import "kexploit/offsets_profile.h"
#import "kexploit/utils.h"
#import "kexploit/TaskRop/vm.h"
#import "kexploit/pe/vfs.h"
#import "kexploit/pe/sbx.h"
#import <zlib.h>

// UI-facing entry points implemented in Engine/kexploit/nonce_probe.m.
void ds_set_ui_mode(int on);
void ds_set_stage_callback(void (*cb)(int stage, const char *detail));
int ds_get_stage(void);
void ds_reset_stage(void);
int ds_prepare_all(void);
int ds_ipa_install_path(const char *path);
const char *ds_last_installed_bundle_id(void);
const char *ds_last_install_error(void);
int ds_expiry_pref_status(void);
int ds_open_app(const char *bundleID);
int ds_respring(void);
int ds_panic(void);
int ds_uninstall_app(const char *bundleID);
void ds_set_signing_profile_path(const char *path);
void ds_set_replace_bundle_id(const char *bundleID);
char *ds_profile_info_json(const char *path);
const char *ds_device_udid(void);
void ds_set_install_options(const char *displayName, const char *bundleID,
                            const char *version, const char *iconPath,
                            const char *const *tweakPaths, int tweakCount,
                            int removeExtensions, int removeWatchApps, int shareFiles, int allowOlder,
                            int removeSupportedDevices, int spoofsAppID);
const char *ds_signing_profile_app_id(void);
const char *ds_signing_profile_team_id(void);
char *ds_installed_apps_json(void);
char *ds_app_data_path(const char *bundleID);
int ds_terminate_app_processes(const char *bundlePath);
char *ds_ipa_info_json(const char *path);
void ds_diag_log(const char *msg);
void ds_log_footprint(const char *tag);
