// Freeside sideload shim
//
// Injected into target apps and their extensions. It makes a development-signed
// app behave like its original App Store copy without changing the code
// signature:
//   - redirects app-group containers to a real granted app group when the
//     profile has one, otherwise to a stable folder in the app's Documents;
//   - redirects keychain access groups to the group the signed app is allowed
//     to use (the same idea as Sideloadly's Sideload Spoofer);
//   - optionally spoofs the in-process application-identifier to TEAM.bundle
//     when the Spoof App ID install option is on.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <string.h>

// dyld interpose pairs. Each replacement calls the original through the
// replacee field: dlsym(RTLD_NEXT) and dlsym on a dlopen handle both return
// the replacement itself once a symbol is interposed.
struct fs_interpose_pair { const void *replacement; const void *replacee; };
extern struct fs_interpose_pair fs_interpose_cq_groups;
extern struct fs_interpose_pair fs_interpose_group_path;
extern struct fs_interpose_pair fs_interpose_task_value;
extern struct fs_interpose_pair fs_interpose_task_values;
extern struct fs_interpose_pair fs_interpose_secitem_add;
extern struct fs_interpose_pair fs_interpose_secitem_copy;
extern struct fs_interpose_pair fs_interpose_secitem_update;
extern struct fs_interpose_pair fs_interpose_secitem_delete;

// Optional App ID spoofing. Freeside's signer flips the OFF marker to ON in a
// per-app copy of this dylib when Install options > Spoof App ID is on, so the
// same shim can be used by apps that want their real App ID or the profile one.
static char fs_spoof_flag[] = "FS_SPOOF_APPID_OFF";

static int fs_spoof_enabled(void) {
    static int enabled = -1;
    if (enabled < 0) {
        volatile char *flag = fs_spoof_flag;
        enabled = (flag[15] == 'O' && flag[16] == 'N' && flag[17] == '!') ? 1 : 0;
    }
    return enabled;
}

/// The App ID the app should see: the signing team plus its own Bundle ID,
/// instead of the explicit App ID carried by the provisioning profile.
static NSString *fs_spoofed_app_id(NSString *actual) {
    if (!fs_spoof_enabled() || ![actual isKindOfClass:[NSString class]] || !actual.length) return nil;
    NSRange dot = [actual rangeOfString:@"."];
    NSString *bundle = [NSBundle mainBundle].bundleIdentifier;
    if (dot.location == NSNotFound || !bundle.length) return nil;
    NSString *team = [actual substringToIndex:dot.location];
    NSString *wanted = [NSString stringWithFormat:@"%@.%@", team, bundle];
    return [wanted isEqualToString:actual] ? nil : wanted;
}

typedef CFTypeRef (*FSCopyEntFn)(void *, CFStringRef, CFErrorRef *);
typedef CFDictionaryRef (*FSCopyEntsFn)(void *, CFArrayRef, CFErrorRef *);
extern CFTypeRef SecTaskCopyValueForEntitlement(void *, CFStringRef, CFErrorRef *);
extern CFDictionaryRef SecTaskCopyValuesForEntitlements(void *, CFArrayRef, CFErrorRef *);

static FSCopyEntFn fs_original_task_copy(void) {
    static FSCopyEntFn orig = NULL;
    if (!orig) orig = (FSCopyEntFn)(uintptr_t)fs_interpose_task_value.replacee;
    return orig;
}

static CFTypeRef fs_task_copy_value(void *task, CFStringRef key, CFErrorRef *error) {
    FSCopyEntFn orig = fs_original_task_copy();
    CFTypeRef value = orig ? orig(task, key, error) : NULL;
    if (!value || !key || CFGetTypeID(value) != CFStringGetTypeID()) return value;
    if (CFStringCompare(key, CFSTR("application-identifier"), 0) != kCFCompareEqualTo) return value;
    NSString *wanted = fs_spoofed_app_id((__bridge NSString *)value);
    if (!wanted) return value;
    CFRelease(value);
    return (CFTypeRef)CFBridgingRetain(wanted);
}

static CFDictionaryRef fs_task_copy_values(void *task, CFArrayRef keys, CFErrorRef *error) {
    static FSCopyEntsFn orig = NULL;
    if (!orig) orig = (FSCopyEntsFn)(uintptr_t)fs_interpose_task_values.replacee;
    CFDictionaryRef dict = orig ? orig(task, keys, error) : NULL;
    if (!dict) return dict;
    CFTypeRef value = CFDictionaryGetValue(dict, CFSTR("application-identifier"));
    if (!value || CFGetTypeID(value) != CFStringGetTypeID()) return dict;
    NSString *wanted = fs_spoofed_app_id((__bridge NSString *)value);
    if (!wanted) return dict;
    NSMutableDictionary *changed = [(__bridge NSDictionary *)dict mutableCopy];
    changed[@"application-identifier"] = wanted;
    CFRelease(dict);
    return (CFDictionaryRef)CFBridgingRetain(changed);
}

static NSString *fs_array_first_string(CFTypeRef value, int skipWildcard) {
    if (!value || CFGetTypeID(value) != CFArrayGetTypeID()) return nil;
    CFArrayRef arr = (CFArrayRef)value;
    CFIndex count = CFArrayGetCount(arr);
    for (CFIndex i = 0; i < count; i++) {
        CFTypeRef item = CFArrayGetValueAtIndex(arr, i);
        if (!item || CFGetTypeID(item) != CFStringGetTypeID()) continue;
        NSString *s = (__bridge NSString *)item;
        if (skipWildcard && [s rangeOfString:@"*"].location != NSNotFound) continue;
        if (s.length) return [s copy];
    }
    return nil;
}

static NSString *fs_allowed_group(void) {
    static NSString *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *sec = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW | RTLD_LOCAL);
        if (!sec) return;
        typedef void *(*CreateTaskFn)(CFAllocatorRef);
        CreateTaskFn createTask = (CreateTaskFn)dlsym(sec, "SecTaskCreateFromSelf");
        FSCopyEntFn copyEnt = fs_original_task_copy();
        if (!createTask || !copyEnt) return;
        void *task = createTask(kCFAllocatorDefault);
        if (!task) return;
        CFTypeRef value = copyEnt(task, CFSTR("com.apple.security.application-groups"), NULL);
        cached = fs_array_first_string(value, 1);
        if (value) CFRelease(value);
        CFRelease((CFTypeRef)task);
    });
    return cached;
}

// MARK: - Fake app-group containers (when the profile has no App Group)

static NSURL *fs_fake_group_root(void) {
    static NSURL *root = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSURL *docs = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        if (!docs) docs = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Documents"] isDirectory:YES];
        root = [docs URLByAppendingPathComponent:@"FakeGroupContainers" isDirectory:YES];
        [fm createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:NULL];
        NSURL *lib = [root URLByAppendingPathComponent:@"Library" isDirectory:YES];
        [fm createDirectoryAtURL:lib withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtURL:[lib URLByAppendingPathComponent:@"Caches" isDirectory:YES] withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtURL:[lib URLByAppendingPathComponent:@"Preferences" isDirectory:YES] withIntermediateDirectories:YES attributes:nil error:NULL];
    });
    return root;
}

static NSURL *fs_fake_group_url(NSString *identifier) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *safe = identifier.length ? identifier : @"default";
    NSMutableString *name = [NSMutableString stringWithCapacity:safe.length];
    for (NSUInteger i = 0; i < safe.length; i++) {
        unichar c = [safe characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_';
        unichar ch = ok ? c : (unichar)'_';
        [name appendString:[NSString stringWithCharacters:&ch length:1]];
    }
    NSURL *dir = [fs_fake_group_root() URLByAppendingPathComponent:name isDirectory:YES];
    if (![fm fileExistsAtPath:dir.path]) {
        [fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        NSURL *lib = [dir URLByAppendingPathComponent:@"Library" isDirectory:YES];
        [fm createDirectoryAtURL:lib withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtURL:[lib URLByAppendingPathComponent:@"Caches" isDirectory:YES] withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtURL:[lib URLByAppendingPathComponent:@"Preferences" isDirectory:YES] withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    return dir;
}

extern void container_query_set_group_identifiers(void *query, const char * const *ids, uint64_t count);
extern char *container_create_or_lookup_app_group_path_by_app_group_identifier(const char *identifier, NSError **error);

static void fs_cq_set_groups(void *query, const char * const *ids, uint64_t count) {
    static void (*orig)(void *, const char * const *, uint64_t) = NULL;
    if (!orig) orig = (void (*)(void *, const char * const *, uint64_t))(uintptr_t)fs_interpose_cq_groups.replacee;
    NSString *g = fs_allowed_group();
    if (orig && g.length) {
        static char buf[256];
        strlcpy(buf, g.UTF8String, sizeof(buf));
        const char *one[1] = { buf };
        orig(query, one, 1);
        return;
    }
    if (orig) orig(query, ids, count);
}

static char *fs_group_path(const char *identifier, NSError **error) {
    static char *(*orig)(const char *, NSError **) = NULL;
    if (!orig) orig = (char *(*)(const char *, NSError **))(uintptr_t)fs_interpose_group_path.replacee;
    NSString *g = fs_allowed_group();
    if (orig && g.length) return orig(g.UTF8String, error);
    NSString *ident = identifier ? [NSString stringWithUTF8String:identifier] : @"";
    NSURL *dir = fs_fake_group_url(ident);
    if (error) *error = nil;
    return dir.path ? strdup(dir.path.UTF8String) : NULL;
}

// MARK: - Keychain access group redirection

typedef OSStatus (*FSSecItemTwoFn)(CFDictionaryRef, CFTypeRef *);
typedef OSStatus (*FSSecItemUpdateFn)(CFDictionaryRef, CFDictionaryRef);
typedef OSStatus (*FSSecItemOneFn)(CFDictionaryRef);

static FSSecItemTwoFn fs_original_secitem_add(void) {
    static FSSecItemTwoFn orig = NULL;
    if (!orig) orig = (FSSecItemTwoFn)(uintptr_t)fs_interpose_secitem_add.replacee;
    return orig;
}
static FSSecItemTwoFn fs_original_secitem_copy(void) {
    static FSSecItemTwoFn orig = NULL;
    if (!orig) orig = (FSSecItemTwoFn)(uintptr_t)fs_interpose_secitem_copy.replacee;
    return orig;
}
static FSSecItemUpdateFn fs_original_secitem_update(void) {
    static FSSecItemUpdateFn orig = NULL;
    if (!orig) orig = (FSSecItemUpdateFn)(uintptr_t)fs_interpose_secitem_update.replacee;
    return orig;
}
static FSSecItemOneFn fs_original_secitem_delete(void) {
    static FSSecItemOneFn orig = NULL;
    if (!orig) orig = (FSSecItemOneFn)(uintptr_t)fs_interpose_secitem_delete.replacee;
    return orig;
}

static NSString *fs_entitlement_keychain_group(void) {
    void *sec = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW | RTLD_LOCAL);
    if (!sec) return nil;
    typedef void *(*CreateTaskFn)(CFAllocatorRef);
    CreateTaskFn createTask = (CreateTaskFn)dlsym(sec, "SecTaskCreateFromSelf");
    FSCopyEntFn copyEnt = fs_original_task_copy();
    if (!createTask || !copyEnt) return nil;
    void *task = createTask(kCFAllocatorDefault);
    if (!task) return nil;
    NSString *found = nil;
    CFTypeRef groups = copyEnt(task, CFSTR("keychain-access-groups"), NULL);
    found = fs_array_first_string(groups, 1);
    if (groups) CFRelease(groups);
    if (!found.length) {
        CFTypeRef appid = copyEnt(task, CFSTR("application-identifier"), NULL);
        if (appid && CFGetTypeID(appid) == CFStringGetTypeID()) {
            NSString *actual = (__bridge NSString *)appid;
            NSRange dot = [actual rangeOfString:@"."];
            NSString *bundle = [NSBundle mainBundle].bundleIdentifier;
            if (dot.location != NSNotFound && bundle.length) {
                found = [NSString stringWithFormat:@"%@.%@", [actual substringToIndex:dot.location], bundle];
            }
        }
        if (appid) CFRelease(appid);
    }
    CFRelease((CFTypeRef)task);
    return found.length ? found : nil;
}

static NSString *fs_keychain_group(void) {
    static NSString *cached = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *found = nil;
        FSSecItemTwoFn copyFn = fs_original_secitem_copy();
        FSSecItemTwoFn addFn = fs_original_secitem_add();
        if (copyFn) {
            NSDictionary *query = @{
                (__bridge NSString *)kSecClass: (__bridge NSString *)kSecClassGenericPassword,
                (__bridge NSString *)kSecAttrAccount: @"dummyItem",
                (__bridge NSString *)kSecAttrService: @"dummyService",
                (__bridge NSString *)kSecReturnAttributes: @YES,
            };
            CFTypeRef result = NULL;
            OSStatus status = copyFn((__bridge CFDictionaryRef)query, &result);
            if (status == errSecItemNotFound && addFn) {
                status = addFn((__bridge CFDictionaryRef)query, &result);
            }
            if (result && CFGetTypeID(result) == CFDictionaryGetTypeID()) {
                CFTypeRef value = CFDictionaryGetValue((CFDictionaryRef)result, kSecAttrAccessGroup);
                if (value && CFGetTypeID(value) == CFStringGetTypeID()) {
                    NSString *candidate = (__bridge NSString *)value;
                    if (candidate.length && [candidate rangeOfString:@"*"].location == NSNotFound) {
                        found = [candidate copy];
                    }
                }
            }
            if (result) CFRelease(result);
        }
        if (!found.length) found = fs_entitlement_keychain_group();
        cached = found;
    });
    return cached;
}

static CFTypeRef fs_rewrite_access_group(CFTypeRef input) {
    if (!input || CFGetTypeID(input) != CFDictionaryGetTypeID()) return input;
    CFDictionaryRef dict = (CFDictionaryRef)input;
    if (!CFDictionaryContainsKey(dict, kSecAttrAccessGroup)) return input;
    NSString *group = fs_keychain_group();
    if (!group.length) return input;
    CFMutableDictionaryRef changed = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, dict);
    if (!changed) return input;
    CFDictionarySetValue(changed, kSecAttrAccessGroup, (__bridge CFStringRef)group);
    CFTypeRef result = CFDictionaryCreateCopy(kCFAllocatorDefault, changed);
    CFRelease(changed);
    return result ? result : input;
}

static OSStatus fs_secitem_add(CFDictionaryRef attributes, CFTypeRef *result) {
    CFTypeRef input = fs_rewrite_access_group((CFTypeRef)attributes);
    FSSecItemTwoFn orig = fs_original_secitem_add();
    OSStatus status = orig ? orig((CFDictionaryRef)input, result) : errSecUnimplemented;
    if (input != (CFTypeRef)attributes) CFRelease(input);
    return status;
}

static OSStatus fs_secitem_copy(CFDictionaryRef query, CFTypeRef *result) {
    CFTypeRef input = fs_rewrite_access_group((CFTypeRef)query);
    FSSecItemTwoFn orig = fs_original_secitem_copy();
    OSStatus status = orig ? orig((CFDictionaryRef)input, result) : errSecUnimplemented;
    if (input != (CFTypeRef)query) CFRelease(input);
    return status;
}

static OSStatus fs_secitem_update(CFDictionaryRef query, CFDictionaryRef attributesToUpdate) {
    CFTypeRef input = fs_rewrite_access_group((CFTypeRef)query);
    CFTypeRef attrs = fs_rewrite_access_group((CFTypeRef)attributesToUpdate);
    FSSecItemUpdateFn orig = fs_original_secitem_update();
    OSStatus status = orig ? orig((CFDictionaryRef)input, (CFDictionaryRef)attrs) : errSecUnimplemented;
    if (attrs != (CFTypeRef)attributesToUpdate) CFRelease(attrs);
    if (input != (CFTypeRef)query) CFRelease(input);
    return status;
}

static OSStatus fs_secitem_delete(CFDictionaryRef query) {
    CFTypeRef input = fs_rewrite_access_group((CFTypeRef)query);
    FSSecItemOneFn orig = fs_original_secitem_delete();
    OSStatus status = orig ? orig((CFDictionaryRef)input) : errSecUnimplemented;
    if (input != (CFTypeRef)query) CFRelease(input);
    return status;
}

// Some third-party keychain wrappers expose an accessGroup property. Point it
// at the allowed group as well, like Sideloadly's Sideload Spoofer does.
static void fs_hook_access_group_properties(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray<NSString *> *classes = @[
            @"FBSDKKeychainStore", @"FBKeychainItemController", @"UICKeyChainStore",
            @"FIRInstallationStore", @"FBKeychainMultiItemController",
            @"SPTAppExtensionKeychainCredentials", @"SPTKeychainManager",
            @"SPTLoginKeychainManager", @"GTMKeychainStore", @"GULKeychainStorage",
            @"KeychainItemWrapper", @"APMKeychainWrapper",
        ];
        for (NSString *name in classes) {
            Class cls = NSClassFromString(name);
            if (!cls) continue;
            SEL sel = NSSelectorFromString(@"accessGroup");
            Method m = class_getInstanceMethod(cls, sel);
            if (!m) continue;
            IMP imp = imp_implementationWithBlock(^id(id obj) {
                (void)obj;
                return fs_keychain_group();
            });
            method_setImplementation(m, imp);
        }
    });
}

#define FS_INTERPOSE(name, replacement, replacee) \
    __attribute__((used)) struct fs_interpose_pair name __attribute__((section("__DATA,__interpose"))) = { \
        (const void *)(unsigned long)&replacement, (const void *)(unsigned long)&replacee };

FS_INTERPOSE(fs_interpose_cq_groups, fs_cq_set_groups, container_query_set_group_identifiers)
FS_INTERPOSE(fs_interpose_group_path, fs_group_path, container_create_or_lookup_app_group_path_by_app_group_identifier)
FS_INTERPOSE(fs_interpose_task_value, fs_task_copy_value, SecTaskCopyValueForEntitlement)
FS_INTERPOSE(fs_interpose_task_values, fs_task_copy_values, SecTaskCopyValuesForEntitlements)
FS_INTERPOSE(fs_interpose_secitem_add, fs_secitem_add, SecItemAdd)
FS_INTERPOSE(fs_interpose_secitem_copy, fs_secitem_copy, SecItemCopyMatching)
FS_INTERPOSE(fs_interpose_secitem_update, fs_secitem_update, SecItemUpdate)
FS_INTERPOSE(fs_interpose_secitem_delete, fs_secitem_delete, SecItemDelete)

@interface NSUserDefaults (FSGroupShim)
- (instancetype)fs_initWithSuiteName:(NSString *)suiteName;
@end

@implementation NSUserDefaults (FSGroupShim)
+ (void)load {
    Method a = class_getInstanceMethod(self, @selector(initWithSuiteName:));
    Method b = class_getInstanceMethod(self, @selector(fs_initWithSuiteName:));
    if (a && b) method_exchangeImplementations(a, b);
    fs_hook_access_group_properties();
}
- (instancetype)fs_initWithSuiteName:(NSString *)suiteName {
    if (suiteName.length && [suiteName hasPrefix:@"group."]) {
        NSString *g = fs_allowed_group();
        if (g.length) return [self fs_initWithSuiteName:g];
    }
    return [self fs_initWithSuiteName:suiteName];
}
@end

@interface NSFileManager (FSGroupShim)
- (NSURL *)fs_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier;
@end

@implementation NSFileManager (FSGroupShim)
+ (void)load {
    Method a = class_getInstanceMethod(self, @selector(containerURLForSecurityApplicationGroupIdentifier:));
    Method b = class_getInstanceMethod(self, @selector(fs_containerURLForSecurityApplicationGroupIdentifier:));
    if (a && b) method_exchangeImplementations(a, b);
}
- (NSURL *)fs_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier {
    NSString *g = fs_allowed_group();
    if (g.length) return [self fs_containerURLForSecurityApplicationGroupIdentifier:g];
    return fs_fake_group_url(groupIdentifier);
}
@end

// MARK: - Clearing the app's saved keychain login on next launch

// Clear all data removes the app's files and writes a small hidden request in
// Documents. On the next launch the app's own process clears its keychain
// items before main() runs. This matters for apps whose signing identity gives
// them an exclusive keychain group (for example Spotify's
// TEAM.<bundle>.extension-credentials): other apps, including Freeside, are
// not allowed to delete those items, but the app itself is.

static NSArray<NSString *> *fs_keychain_groups(void) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    void *sec = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW | RTLD_LOCAL);
    if (!sec) return out;
    typedef void *(*CreateTaskFn)(CFAllocatorRef);
    CreateTaskFn createTask = (CreateTaskFn)dlsym(sec, "SecTaskCreateFromSelf");
    FSCopyEntFn copyEnt = fs_original_task_copy();
    if (!createTask || !copyEnt) return out;
    void *task = createTask(kCFAllocatorDefault);
    if (!task) return out;
    CFTypeRef value = copyEnt(task, CFSTR("keychain-access-groups"), NULL);
    if (value && CFGetTypeID(value) == CFArrayGetTypeID()) {
        CFArrayRef arr = (CFArrayRef)value;
        for (CFIndex i = 0; i < CFArrayGetCount(arr); i++) {
            CFTypeRef item = CFArrayGetValueAtIndex(arr, i);
            if (item && CFGetTypeID(item) == CFStringGetTypeID()) {
                NSString *group = (__bridge NSString *)item;
                if (group.length) [out addObject:[group copy]];
            }
        }
    }
    if (value) CFRelease(value);
    CFRelease((CFTypeRef)task);
    return out;
}

static NSString *fs_team_identifier(void) {
    void *sec = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW | RTLD_LOCAL);
    if (!sec) return nil;
    typedef void *(*CreateTaskFn)(CFAllocatorRef);
    CreateTaskFn createTask = (CreateTaskFn)dlsym(sec, "SecTaskCreateFromSelf");
    FSCopyEntFn copyEnt = fs_original_task_copy();
    if (!createTask || !copyEnt) return nil;
    void *task = createTask(kCFAllocatorDefault);
    if (!task) return nil;
    NSString *team = nil;
    CFTypeRef value = copyEnt(task, CFSTR("com.apple.developer.team-identifier"), NULL);
    if (value && CFGetTypeID(value) == CFStringGetTypeID()) team = [(__bridge NSString *)value copy];
    if (value) CFRelease(value);
    if (!team.length) {
        CFTypeRef appid = copyEnt(task, CFSTR("application-identifier"), NULL);
        if (appid && CFGetTypeID(appid) == CFStringGetTypeID()) {
            NSString *actual = (__bridge NSString *)appid;
            NSRange dot = [actual rangeOfString:@"."];
            if (dot.location != NSNotFound && dot.location > 0) team = [actual substringToIndex:dot.location];
        }
        if (appid) CFRelease(appid);
    }
    CFRelease((CFTypeRef)task);
    return team;
}

static NSString *fs_strip_team_suffix(NSString *bundle, NSString *team) {
    if (!bundle.length || !team.length) return nil;
    NSString *suffix = [@"." stringByAppendingString:team];
    if (![bundle hasSuffix:suffix]) return nil;
    NSString *base = [bundle substringToIndex:bundle.length - suffix.length];
    return base.length ? base : nil;
}

static void fs_shim_debug_log(NSString *line) {
#ifdef FS_SHIM_DEBUG
    NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    NSString *path = [docs stringByAppendingPathComponent:@".freeside_shim.log"];
    FILE *fp = fopen(path.fileSystemRepresentation, "a");
    if (!fp) return;
    fprintf(fp, "%s\n", line.UTF8String);
    fclose(fp);
#else
    (void)line;
#endif
}

static BOOL fs_keychain_value_matches(id value, NSArray<NSString *> *patterns) {
    if (![value isKindOfClass:[NSString class]] || ![value length]) return NO;
    NSString *lower = [(NSString *)value lowercaseString];
    for (NSString *pattern in patterns) {
        if (pattern.length && [lower containsString:pattern]) return YES;
    }
    return NO;
}

static NSUInteger fs_clear_keychain_from_marker(void) {
    NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    NSString *marker = [docs stringByAppendingPathComponent:@".freeside_clear_keychain"];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:marker]) return 0;
    NSString *text = [NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:NULL] ?: @"";
    [fm removeItemAtPath:marker error:NULL];

    FSSecItemTwoFn copyFn = fs_original_secitem_copy();
    FSSecItemOneFn deleteFn = fs_original_secitem_delete();
    if (!copyFn || !deleteFn) return 0;

    NSMutableArray<NSString *> *patterns = [NSMutableArray array];
    NSString *bundle = [NSBundle mainBundle].bundleIdentifier;
    NSString *team = fs_team_identifier();
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    if (bundle.length) [ids addObject:bundle];
    NSString *original = fs_strip_team_suffix(bundle, team);
    if (original.length) [ids addObject:original];
    for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *value = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (value.length) [ids addObject:value];
    }
    for (NSString *value in ids) {
        NSString *lower = value.lowercaseString;
        if (lower.length && ![patterns containsObject:lower]) [patterns addObject:lower];
    }
    fs_shim_debug_log([NSString stringWithFormat:@"keychain clear begin bundle=%@ patterns=%@", bundle ?: @"?", patterns]);

    NSArray<NSString *> *groups = fs_keychain_groups();
    NSArray<NSString *> *classes = @[
        (__bridge NSString *)kSecClassGenericPassword,
        (__bridge NSString *)kSecClassInternetPassword
    ];
    NSArray<NSString *> *matchKeys = @[
        (__bridge NSString *)kSecAttrService,
        (__bridge NSString *)kSecAttrAccount,
        (__bridge NSString *)kSecAttrLabel,
        (__bridge NSString *)kSecAttrDescription
    ];
    NSUInteger deleted = 0;

    /// Read the app's private-group items first. Their credential blobs also
    /// identify saved-login copies an app may keep in the shared keychain group
    /// (for example accounts saved for switching users).
    NSMutableArray<NSData *> *secretBlobs = [NSMutableArray array];
    for (NSString *group in groups) {
        if ([group rangeOfString:@"*"].location != NSNotFound) continue;
        for (NSString *cls in classes) {
            NSDictionary *query = @{
                (__bridge NSString *)kSecClass: cls,
                (__bridge NSString *)kSecAttrAccessGroup: group,
                (__bridge NSString *)kSecReturnAttributes: @YES,
                (__bridge NSString *)kSecReturnData: @YES,
                (__bridge NSString *)kSecMatchLimit: (__bridge NSString *)kSecMatchLimitAll
            };
            CFTypeRef result = NULL;
            OSStatus st = copyFn((__bridge CFDictionaryRef)query, &result);
            if (st != errSecSuccess || !result) {
                if (result) CFRelease(result);
                continue;
            }
            NSArray *items = nil;
            if (CFGetTypeID(result) == CFArrayGetTypeID()) items = (__bridge NSArray *)result;
            else if (CFGetTypeID(result) == CFDictionaryGetTypeID()) items = @[(__bridge NSDictionary *)result];
            for (NSDictionary *item in items) {
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                id raw = item[(__bridge NSString *)kSecValueData];
                if (![raw isKindOfClass:[NSData class]]) continue;
                NSData *data = raw;
                BOOL added = NO;
                if (data.length >= 8 && memcmp(data.bytes, "bplist00", 8) == 0) {
                    id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
                    if ([plist isKindOfClass:[NSDictionary class]]) {
                        id objects = ((NSDictionary *)plist)[@"$objects"];
                        if ([objects isKindOfClass:[NSArray class]]) {
                            for (id object in objects) {
                                if ([object isKindOfClass:[NSData class]] && [(NSData *)object length] >= 24) {
                                    [secretBlobs addObject:object];
                                    added = YES;
                                }
                            }
                        }
                    }
                }
                if (!added && data.length >= 24) [secretBlobs addObject:data];
            }
            CFRelease(result);
        }
        for (NSString *cls in classes) {
            NSDictionary *query = @{
                (__bridge NSString *)kSecClass: cls,
                (__bridge NSString *)kSecAttrAccessGroup: group
            };
            OSStatus st = deleteFn((__bridge CFDictionaryRef)query);
            fs_shim_debug_log([NSString stringWithFormat:@"exclusive group=%@ class=%@ status=%d", group, cls, (int)st]);
            if (st == errSecSuccess) deleted++;
        }
    }
    fs_shim_debug_log([NSString stringWithFormat:@"identity blobs=%lu", (unsigned long)secretBlobs.count]);

    /// Shared wildcard groups can hold items from other sideloaded apps. Remove
    /// items named after this app, or items carrying the same credential blob
    /// as the app's own private keychain item.
    for (NSString *group in groups) {
        if ([group rangeOfString:@"*"].location == NSNotFound) continue;
        for (NSString *cls in classes) {
            NSDictionary *query = @{
                (__bridge NSString *)kSecClass: cls,
                (__bridge NSString *)kSecAttrAccessGroup: group,
                (__bridge NSString *)kSecReturnAttributes: @YES,
                (__bridge NSString *)kSecReturnData: @YES,
                (__bridge NSString *)kSecReturnPersistentRef: @YES,
                (__bridge NSString *)kSecMatchLimit: (__bridge NSString *)kSecMatchLimitAll
            };
            CFTypeRef result = NULL;
            OSStatus st = copyFn((__bridge CFDictionaryRef)query, &result);
            if (st != errSecSuccess || !result) {
                if (result) CFRelease(result);
                continue;
            }
            NSArray *items = nil;
            if (CFGetTypeID(result) == CFArrayGetTypeID()) items = (__bridge NSArray *)result;
            else if (CFGetTypeID(result) == CFDictionaryGetTypeID()) items = @[(__bridge NSDictionary *)result];
            for (NSDictionary *item in items) {
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                NSString *reason = nil;
                for (NSString *key in matchKeys) {
                    if (fs_keychain_value_matches(item[key], patterns)) { reason = @"name"; break; }
                }
                if (!reason && secretBlobs.count) {
                    id raw = item[(__bridge NSString *)kSecValueData];
                    if ([raw isKindOfClass:[NSData class]]) {
                        NSData *data = raw;
                        for (NSData *blob in secretBlobs) {
                            if (blob.length && blob.length <= data.length &&
                                [data rangeOfData:blob options:0 range:NSMakeRange(0, data.length)].location != NSNotFound) {
                                reason = @"credential";
                                break;
                            }
                        }
                    }
                }
                if (!reason) continue;
                id persistent = item[(__bridge NSString *)kSecValuePersistentRef];
                OSStatus ds = errSecParam;
                if ([persistent isKindOfClass:[NSData class]]) {
                    NSDictionary *del = @{ (__bridge NSString *)kSecValuePersistentRef: persistent };
                    ds = deleteFn((__bridge CFDictionaryRef)del);
                }
                if (ds != errSecSuccess) {
                    NSMutableDictionary *del = [@{
                        (__bridge NSString *)kSecClass: cls,
                        (__bridge NSString *)kSecAttrAccessGroup: group
                    } mutableCopy];
                    for (NSString *key in matchKeys) {
                        id value = item[key];
                        if ([value isKindOfClass:[NSString class]]) del[key] = value;
                    }
                    ds = deleteFn((__bridge CFDictionaryRef)del);
                }
                fs_shim_debug_log([NSString stringWithFormat:@"shared group=%@ reason=%@ status=%d", group, reason, (int)ds]);
                if (ds == errSecSuccess) deleted++;
            }
            CFRelease(result);
        }
    }
    fs_shim_debug_log([NSString stringWithFormat:@"keychain clear done deleted=%lu", (unsigned long)deleted]);
    return deleted;
}

__attribute__((constructor)) static void fs_clear_keychain_on_launch(void) {
    @autoreleasepool {
        fs_clear_keychain_from_marker();
    }
}

