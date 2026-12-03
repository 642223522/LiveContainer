#import "LCSharedUtils.h"
#import "FoundationPrivate.h"
#import "UIKitPrivate.h"
#import "utils.h"
@import MachO;

extern NSUserDefaults *lcUserDefaults;
extern NSString *lcAppUrlScheme;
extern NSBundle *lcMainBundle;

NSString* FBSOpenApplicationOptionKeyActivateAsClassic = @"__ActivateAsClassic";
NSString* FBSOpenApplicationOptionKeyPayloadURL = @"__PayloadURL";

@implementation LCSharedUtils

+ (NSString*) teamIdentifier {
    static NSString* ans = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
#if !TARGET_OS_SIMULATOR
        void* taskSelf = SecTaskCreateFromSelf(NULL);
        CFErrorRef error = NULL;
        CFTypeRef cfans = SecTaskCopyValueForEntitlement(taskSelf, CFSTR("com.apple.developer.team-identifier"), &error);
        if(cfans && CFGetTypeID(cfans) == CFStringGetTypeID()) {
            ans = (__bridge NSString*)cfans;
        }
        CFRelease(taskSelf);
#endif
        if(!ans) {
            // the above seems not to work if the device is jailbroken by Palera1n, so we use the public api one as backup
            // https://stackoverflow.com/a/11841898
            NSString *tempAccountName = @"bundleSeedID";
            NSDictionary *query = @{
                (__bridge NSString *)kSecClass : (__bridge NSString *)kSecClassGenericPassword,
                (__bridge NSString *)kSecAttrAccount : tempAccountName,
                (__bridge NSString *)kSecAttrService : @"",
                (__bridge NSString *)kSecReturnAttributes: (__bridge NSNumber *)kCFBooleanTrue,
            };
            CFDictionaryRef result = nil;
            OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
            if (status == errSecItemNotFound)
                status = SecItemAdd((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
            if (status == errSecSuccess) {
                status = SecItemDelete((__bridge CFDictionaryRef)query); // remove temp item
                NSDictionary *dict = (__bridge_transfer NSDictionary *)result;
                NSString *accessGroup = dict[(__bridge NSString *)kSecAttrAccessGroup];
                NSArray *components = [accessGroup componentsSeparatedByString:@"."];
                NSString *bundleSeedID = [[components objectEnumerator] nextObject];
                ans = bundleSeedID;
            }
        }
    });
    return ans;
}

+ (NSString *)appGroupID {
    static dispatch_once_t once;
    static NSString *appGroupID = @"Unknown";
    dispatch_once(&once, ^{
        NSArray* possibleAppGroups = @[
            [@"group.com.SideStore.SideStore" stringByAppendingPathExtension:[self teamIdentifier]],
            [@"group.com.rileytestut.AltStore" stringByAppendingPathExtension:[self teamIdentifier]]
        ];
        
        // we prefer app groups with "Apps" in it, which indicate this app group is actually used by the store.
        for (NSString *group in possibleAppGroups) {
            NSURL *path = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
            if(!path) {
                continue;
            }
            NSURL *bundlePath = [path URLByAppendingPathComponent:@"Apps"];
            if ([NSFileManager.defaultManager fileExistsAtPath:bundlePath.path]) {
                // This will fail if LiveContainer is installed in both stores, but it should never be the case
                appGroupID = group;
                return;
            }
        }
        
        // if no "Apps" is found, we choose a valid group
        for (NSString *group in possibleAppGroups) {
            NSURL *path = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
            if(!path) {
                continue;
            }
            appGroupID = group;
            return;
        }
        
        // if no possibleAppGroup is found, we detect app group from entitlement file
        // Cache app group after importing cert so we don't have to analyze executable every launch
        NSString *cached = [lcUserDefaults objectForKey:@"LCAppGroupID"];
        if (cached && [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:cached]) {
            appGroupID = cached;
            return;
        }
        CFErrorRef error = NULL;
        void* taskSelf = SecTaskCreateFromSelf(NULL);
        CFTypeRef value = SecTaskCopyValueForEntitlement(taskSelf, CFSTR("com.apple.security.application-groups"), &error);
        CFRelease(taskSelf);
        
        if(!value) {
            return;
        }
        NSArray* appGroups = (__bridge NSArray *)value;
        if(appGroups.count > 0) {
            appGroupID = [appGroups firstObject];
        }
    });
    return appGroupID;
}

+ (NSURL*) appGroupPath {
    static NSURL *appGroupPath = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        appGroupPath = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:[LCSharedUtils appGroupID]];
    });
    return appGroupPath;
}

+ (NSString *)certificatePassword {
    NSUserDefaults* nud = NSUserDefaults.lcSharedDefaults ?: NSUserDefaults.standardUserDefaults;
    return [nud objectForKey:@"LCCertificatePassword"];
}

+ (BOOL)launchToGuestAppWithClassicMode:(NSUInteger)classicMode {
    void (^completionHandler)(BOOL) = ^(BOOL success) {
        // syscall(SYS_ptrace, PT_DENY_ATTACH, 0, 0, 0);
        __asm__ __volatile__ (
                              "mov x0, #31\n"
                              "mov x16, #26\n"
                              "svc #0x80"
                              );
        raise(SIGKILL);
    };
    
    if (!self.certificatePassword) {
        NSString *urlScheme = nil;
        NSString *tsPath = [NSString stringWithFormat:@"%@/../_TrollStore", NSBundle.mainBundle.bundlePath];
        if (!access(tsPath.UTF8String, F_OK)) {
            urlScheme = @"apple-magnifier://enable-jit?bundle-id=%@";
        }
        
        if(urlScheme) {
            NSURL *launchURL = [NSURL URLWithString:[NSString stringWithFormat:urlScheme, NSBundle.mainBundle.bundleIdentifier]];
            UIApplication *application = [NSClassFromString(@"UIApplication") sharedApplication];
            [application openURL:launchURL options:@{} completionHandler:completionHandler];
            return YES;
        }
    }

    int tries = 2;
    _LSOpenConfiguration *configuration = [[PrivClass(_LSOpenConfiguration) alloc] init];
    if(classicMode) {
        NSMutableDictionary* dict = [NSMutableDictionary new];
        dict[FBSOpenApplicationOptionKeyActivateAsClassic] = @(classicMode);
        configuration.frontBoardOptions = dict;
    }
    LSApplicationWorkspace* workspace = [PrivClass(LSApplicationWorkspace) defaultWorkspace];
    
    for (int i = 0; i < tries; i++) {
        [workspace openApplicationWithBundleIdentifier:NSUserDefaults.lcMainBundle.bundleIdentifier
                                         configuration:configuration
                                     completionHandler:^(BOOL success, NSError* error) {
            completionHandler(success);
        }];
    }
    return YES;
}

+ (BOOL)launchToGuestAppWithURL:(NSURL *)url {
    NSURLComponents* components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if(![components.host isEqualToString:@"livecontainer-launch"]) return NO;

    NSString* launchBundleId = nil;
    NSString* openUrl = nil;
    NSString* containerFolderName = nil;
    for (NSURLQueryItem* queryItem in components.queryItems) {
        if ([queryItem.name isEqualToString:@"bundle-name"]) {
            launchBundleId = queryItem.value;
        } else if ([queryItem.name isEqualToString:@"open-url"]){
            NSData *decodedData = [[NSData alloc] initWithBase64EncodedString:queryItem.value options:0];
            openUrl = [[NSString alloc] initWithData:decodedData encoding:NSUTF8StringEncoding];
        } else if ([queryItem.name isEqualToString:@"container-folder-name"]) {
            containerFolderName = queryItem.value;
        }
    }
    if(launchBundleId) {
        if (openUrl) {
            [lcUserDefaults setObject:openUrl forKey:@"launchAppUrlScheme"];
        }
        
        // Attempt to restart LiveContainer with the selected guest app
        [lcUserDefaults setObject:launchBundleId forKey:@"selected"];
        [lcUserDefaults setObject:containerFolderName forKey:@"selectedContainer"];
        bool isSharedApp = false;
        NSBundle *appBundle = [self findBundleWithBundleId:launchBundleId isSharedAppOut:&isSharedApp];
        NSDictionary *appInfo = [NSDictionary dictionaryWithContentsOfFile:
            [appBundle.bundlePath stringByAppendingPathComponent:@"LCAppInfo.plist"]];
        NSUInteger classicMode = [appInfo[@"classicMode"] boolValue]
            ? [appInfo[@"LCClassicModeCache"][@"defaultClassicMode"] unsignedIntegerValue]
            : 0;
        return [self launchToGuestAppWithClassicMode:classicMode];
    }
    
    return NO;
}

+ (void)setWebPageUrlForNextLaunch:(NSString*) urlString {
    [lcUserDefaults setObject:urlString forKey:@"webPageToOpen"];
}

+ (NSURL*)containerLockPath {
    static dispatch_once_t once;
    static NSURL *infoPath;
    
    dispatch_once(&once, ^{
        infoPath = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"LiveContainer/containerLock.plist"];
    });
    return infoPath;
}

+ (BOOL)isLCSchemeInUse:(NSString*)lc {
    NSURL* infoPath = [self containerLockPath];
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithContentsOfFile:infoPath.path];
    if (!info) {
        return NO;
    }
    
    NSNumber* num57 = info[lc];
    if(![num57 isKindOfClass:NSNumber.class]) {
        return NO;
    }
    
    uint64_t val57 = [num57 longLongValue];
    audit_token_t token;
    token.val[5] = val57 >> 32;
    token.val[7] = val57 & 0xffffffff;
    
    errno = 0;
    csops_audittoken(token.val[5], 0, NULL, 0, &token);
    return errno != ESRCH;
}

+ (NSString*)getContainerUsingLCSchemeWithFolderName:(NSString*)folderName {
    NSURL* infoPath = [self containerLockPath];
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithContentsOfFile:infoPath.path];
    if (!info) {
        return nil;
    }
    
    NSDictionary* appUsageInfo = info[folderName];
    if (!appUsageInfo) {
        return nil;
    }
    uint64_t val57 = [appUsageInfo[@"auditToken57"] longLongValue];
    audit_token_t token;
    token.val[5] = val57 >> 32;
    token.val[7] = val57 & 0xffffffff;
    
    errno = 0;
    csops_audittoken(token.val[5], 0, NULL, 0, &token);
    return errno==ESRCH ? nil : appUsageInfo[@"runningLC"];
}

// lc can be something like livecontainer or livecontainer2.liveprocess, such that one LC can jump to another LC hosting the multitask app when user presses run while it's running
+ (void)setContainerUsingByLC:(NSString*)lc folderName:(NSString*)folderName auditToken:(uint64_t)val57 {
    NSURL* infoPath = [self containerLockPath];
    
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithContentsOfFile:infoPath.path];
    if (!info) {
        info = [NSMutableDictionary new];
    }
    
    if(val57 == 0) {
        audit_token_t token;
        mach_msg_type_number_t size = TASK_AUDIT_TOKEN_COUNT;
        
        kern_return_t kr = task_info(mach_task_self(), TASK_AUDIT_TOKEN, (task_info_t)&token, &size);
        if (kr != KERN_SUCCESS) {
            NSLog(@"Error getting task audit_token");
        }
        val57 = token.val[7] | ((uint64_t)token.val[5] << 32);
    }
    info[folderName] = @{
        @"runningLC": lc,
        @"auditToken57": @(val57)
    };
    
    info[lc] = @(val57);

    [info writeBinToFile:infoPath.path atomically:YES];
}

// move app data to private folder to prevent 0xdead10cc https://forums.developer.apple.com/forums/thread/126438
// This method is here for backward compatability, 0xdead10cc is already resolved.
+ (void)moveSharedAppFolderBack {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *libraryPathUrl = [fm URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask]
        .lastObject;
    NSURL *docPathUrl = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask]
        .lastObject;
    NSURL *appGroupFolder = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"LiveContainer"];
    
    NSError *error;
    NSString *sharedAppDataFolderPath = [libraryPathUrl.path stringByAppendingPathComponent:@"SharedDocuments"];
    if(![fm fileExistsAtPath:sharedAppDataFolderPath]){
        return;
    }
    // move all apps in shared folder back
    NSArray<NSString *> * sharedDataFoldersToMove = [fm contentsOfDirectoryAtPath:sharedAppDataFolderPath error:&error];
    
    // something went wrong with app group
    if(!appGroupFolder && sharedDataFoldersToMove.count > 0) {
        [lcUserDefaults setObject:@"LiveContainer was unable to move the data of shared app back because LiveContainer cannot access app group. Please check JITLess diagnose page in LiveContainer settings for more information." forKey:@"error"];
        return;
    }
    
    for(int i = 0; i < [sharedDataFoldersToMove count]; ++i) {
        NSString* destPath = [appGroupFolder.path stringByAppendingPathComponent:[NSString stringWithFormat:@"Data/Application/%@", sharedDataFoldersToMove[i]]];
        if([fm fileExistsAtPath:destPath]) {
            [fm
             moveItemAtPath:[sharedAppDataFolderPath stringByAppendingPathComponent:sharedDataFoldersToMove[i]]
             toPath:[docPathUrl.path stringByAppendingPathComponent:[NSString stringWithFormat:@"FOLDER_EXISTS_AT_APP_GROUP_%@", sharedDataFoldersToMove[i]]]
             error:&error
            ];
            
        } else {
            [fm
             moveItemAtPath:[sharedAppDataFolderPath stringByAppendingPathComponent:sharedDataFoldersToMove[i]]
             toPath:destPath
             error:&error
            ];
        }
    }
    
}

+ (NSBundle*)findBundleWithBundleId:(NSString*)bundleId isSharedAppOut:(bool*)isSharedAppOut {
    NSString *docPath = [NSString stringWithFormat:@"%s/Documents", getenv("LC_HOME_PATH")];
    
    NSURL *appGroupFolder = nil;
    
    NSString *bundlePath = [NSString stringWithFormat:@"%@/Applications/%@", docPath, bundleId];
    NSBundle *appBundle;
    if([NSFileManager.defaultManager fileExistsAtPath:bundlePath]) {
        appBundle = [[NSBundle alloc] initWithPath:bundlePath];
    }

    // not found locally, let's look for the app in shared folder
    if (!appBundle) {
        appGroupFolder = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"LiveContainer"];
        
        bundlePath = [NSString stringWithFormat:@"%@/Applications/%@", appGroupFolder.path, bundleId];
        if([NSFileManager.defaultManager fileExistsAtPath:bundlePath]) {
            appBundle = [[NSBundle alloc] initWithPath:bundlePath];
        }
        if(appBundle) {
            *isSharedAppOut = true;
        }
    } else {
        *isSharedAppOut = false;
    }
    return appBundle;
}

// This method is here for backward compatability, preferences is direcrly saved to app's preference folder.
+ (void)dumpPreferenceToPath:(NSString*)plistLocationTo dataUUID:(NSString*)dataUUID {
    NSFileManager* fm = [[NSFileManager alloc] init];
    NSError* error1;
    
    NSDictionary* preferences = [lcUserDefaults objectForKey:dataUUID];
    if(!preferences) {
        return;
    }
    
    [fm createDirectoryAtPath:plistLocationTo withIntermediateDirectories:YES attributes:@{} error:&error1];
    for(NSString* identifier in preferences) {
        NSDictionary* preference = preferences[identifier];
        NSString *itemPath = [plistLocationTo stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.plist", identifier]];
        if([preference count] == 0) {
            // Attempt to delete the file
            [fm removeItemAtPath:itemPath error:&error1];
            continue;
        }
        [preference writeToFile:itemPath atomically:YES];
    }
    [lcUserDefaults removeObjectForKey:dataUUID];
}

+ (NSString*)findDefaultContainerWithBundleId:(NSString*)bundleId {
    // find app's default container
    NSURL* appGroupFolder = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"LiveContainer"];
    
    NSString* bundleInfoPath = [NSString stringWithFormat:@"%@/Applications/%@/LCAppInfo.plist", appGroupFolder.path, bundleId];
    NSDictionary* infoDict = [NSDictionary dictionaryWithContentsOfFile:bundleInfoPath];
    return infoDict[@"LCDataUUID"];
}

+ (NSArray<NSString*>*)lcUnorderedUrlSchemes {
    NSArray<NSString *> *defaultSchemes = @[@"livecontainer", @"livecontainer2", @"livecontainer3"];
    return defaultSchemes;
}

+ (NSArray<NSString*>*)lcUrlSchemes {
    NSArray<NSString *> *defaultSchemes = [self lcUnorderedUrlSchemes];
    NSSet<NSString *> *allowedSchemes = [NSSet setWithArray:defaultSchemes];
    NSMutableArray<NSString *> *result = [NSMutableArray array];

    id savedValue = [NSUserDefaults.lcSharedDefaults objectForKey:@"LCMultiLaunchPriority"];
    if([savedValue isKindOfClass:NSArray.class]) {
        for(id value in (NSArray *)savedValue) {
            if(![value isKindOfClass:NSString.class]) {
                continue;
            }

            NSString *scheme = [(NSString *)value lowercaseString];
            if(![allowedSchemes containsObject:scheme] || [result containsObject:scheme]) {
                continue;
            }

            [result addObject:scheme];
        }
    }

    for(NSString *scheme in defaultSchemes) {
        if(![result containsObject:scheme]) {
            [result addObject:scheme];
        }
    }

    return result;
}

#pragma mark - duo v24: built-in StikJIT headless attach (route A)
//
// The app bundle carries StikJIT.framework + StikJITHeadless.framework
// (staged by build_github.sh, same pattern as the built-in SideStore /
// StikDebug guests). The headless payload is executed by spawning a
// LiveProcess extension request whose appInfo dictionary carries
// customPayloadDylib/customPayloadEntry -- the upstream LiveProcess
// channel (LiveProcess/main.m dlopens the payload and calls its
// StikJITHeadlessMain entry). The payload attaches a debugger to the
// process that requested the extension, so every spawn below is issued
// by the target process itself: the host main process for classic-mode
// guests (askForJIT), the guest process for multitask guests (driven
// from LCBootstrap via the launch flag / Darwin poke below).

extern char *sandbox_extension_issue_file(const char *path, const char *extension_class);

static NSMutableSet *lcStikJITLiveExtensions = nil;
static NSString *lcStikJITGuestAppName = nil;
static BOOL lcStikJITAttachInFlight = NO;
static NSTimeInterval lcStikJITLastPokeHandled = 0;

+ (NSString *)lcLiveProcessBundleIdentifier {
    NSBundle *hostBundle = lcMainBundle ?: NSBundle.mainBundle;
    NSBundle *liveProcessBundle = [NSBundle bundleWithPath:[hostBundle.builtInPlugInsPath stringByAppendingPathComponent:@"LiveProcess.appex"]];
    if (liveProcessBundle) {
        return liveProcessBundle.bundleIdentifier;
    }
    return [[[@"com.kdt.livecontainer" stringByAppendingPathExtension:[self teamIdentifier]]
             stringByAppendingPathExtension:@"LiveProcess"] copy];
}

+ (NSString *)lcHostDocumentsPath {
    // In a guest process NSHomeDirectory() is spoofed to the guest
    // container; LC_HOME_PATH always points at the host home.
    const char *lcHome = getenv("LC_HOME_PATH");
    if (lcHome && lcHome[0]) {
        return [[NSString stringWithUTF8String:lcHome] stringByAppendingPathComponent:@"Documents"];
    }
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
}

+ (NSString *)lcStikJITDirectoryPath {
    NSString *dir = [[self lcHostDocumentsPath] stringByAppendingPathComponent:@"StikJIT"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (BOOL)lcStikJITHeadlessAvailable {
    NSString *base = (lcMainBundle ?: NSBundle.mainBundle).bundlePath;
    BOOL headless = [NSFileManager.defaultManager fileExistsAtPath:[base stringByAppendingPathComponent:@"Frameworks/StikJITHeadless.framework/StikJITHeadless"]];
    BOOL stikjit = [NSFileManager.defaultManager fileExistsAtPath:[base stringByAppendingPathComponent:@"Frameworks/StikJIT.framework/StikJIT"]];
    return headless && stikjit;
}

+ (BOOL)lcSyncStikJITAssets {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *docs = [self lcHostDocumentsPath];
    NSString *stikDir = [self lcStikJITDirectoryPath];
    NSString *debugDir = [docs stringByAppendingPathComponent:@"StikDebug"];
    NSString *srcPairing = [debugDir stringByAppendingPathComponent:@"pairingFile.plist"];
    NSString *dstPairing = [stikDir stringByAppendingPathComponent:@"pairingFile.plist"];
    // Pairing: prefer the freshest copy between the built-in StikDebug
    // home (Documents/StikDebug) and the host StikJIT dir. Device-local
    // only -- the file never leaves the device.
    BOOL srcExists = [fm fileExistsAtPath:srcPairing];
    BOOL dstExists = [fm fileExistsAtPath:dstPairing];
    if (srcExists && dstExists) {
        NSDate *srcDate = [fm attributesOfItemAtPath:srcPairing error:nil][NSFileModificationDate];
        NSDate *dstDate = [fm attributesOfItemAtPath:dstPairing error:nil][NSFileModificationDate];
        if ([srcDate compare:dstDate] == NSOrderedDescending) {
            [fm removeItemAtPath:dstPairing error:nil];
            [fm copyItemAtPath:srcPairing toPath:dstPairing error:nil];
        }
    } else if (srcExists) {
        [fm copyItemAtPath:srcPairing toPath:dstPairing error:nil];
    } else if (dstExists) {
        // feed the built-in StikDebug guest from the host copy
        [fm createDirectoryAtPath:debugDir withIntermediateDirectories:YES attributes:nil error:nil];
        [fm copyItemAtPath:dstPairing toPath:srcPairing error:nil];
    }
    // DDI: mirror the built-in StikDebug's downloaded images when the
    // host side has none yet.
    NSString *srcDDI = [debugDir stringByAppendingPathComponent:@"DDI"];
    NSString *dstDDI = [stikDir stringByAppendingPathComponent:@"DDI"];
    if ([fm fileExistsAtPath:srcDDI] && ![fm fileExistsAtPath:[dstDDI stringByAppendingPathComponent:@"Image.dmg"]]) {
        [fm removeItemAtPath:dstDDI error:nil];
        [fm copyItemAtPath:srcDDI toPath:dstDDI error:nil];
    }
    NSString *srcCryptex = [debugDir stringByAppendingPathComponent:@"DDI_Cryptex"];
    NSString *dstCryptex = [stikDir stringByAppendingPathComponent:@"DDI_Cryptex"];
    if ([fm fileExistsAtPath:srcCryptex] && ![fm fileExistsAtPath:dstCryptex]) {
        [fm copyItemAtPath:srcCryptex toPath:dstCryptex error:nil];
    }
    return [fm fileExistsAtPath:dstPairing];
}

+ (BOOL)lcStikJITPairingAvailable {
    return [self lcSyncStikJITAssets];
}

+ (NSString *)lcAutoJITScriptForAppName:(NSString *)appName {
    // Mirrors StikDebug's automatic script assignment table; anything
    // unlisted (and every unknown app) uses universal.js, like the
    // sample's TXM default.
    if (appName.length) {
        NSDictionary *special = @{
            @"Geode": @"Geode.js",
            @"UTM": @"legacy.js",
            @"DolphiniOS": @"legacy.js",
            @"Flycast": @"legacy.js",
            @"ARMSX2 iOS": @"legacy.js",
            @"maciOS": @"maciOS.js",
        };
        for (NSString *key in special) {
            if ([appName isEqualToString:key] || [appName containsString:key]) {
                return special[key];
            }
        }
    }
    return @"universal.js";
}

+ (BOOL)lcIsProcessDebugged:(pid_t)pid {
    int flags = 0;
    csops(pid, 0, &flags, sizeof(flags));
    return (flags & CS_DEBUGGED) != 0;
}

+ (void)lcSpawnStikJITOperation:(NSString *)operation targetPID:(pid_t)pid script:(NSString *)script forceScript:(BOOL)force completion:(void(^)(BOOL spawned))completion {
    NSString *extId = [self lcLiveProcessBundleIdentifier];
    NSError *error = nil;
    NSExtension *extension = extId ? [NSExtension extensionWithIdentifier:extId error:&error] : nil;
    if (!extension) {
        if (completion) completion(NO);
        return;
    }
    [self lcSyncStikJITAssets];
    NSString *stikDir = [self lcStikJITDirectoryPath];
    NSString *pairingPath = [stikDir stringByAppendingPathComponent:@"pairingFile.plist"];
    NSString *base = (lcMainBundle ?: NSBundle.mainBundle).bundlePath;
    NSString *payloadDylib = [base stringByAppendingPathComponent:@"Frameworks/StikJITHeadless.framework/StikJITHeadless"];
    NSMutableDictionary *payload = [@{
        @"customPayloadDylib": payloadDylib,
        @"customPayloadEntry": @"StikJITHeadlessMain",
        @"operation": operation,
        @"pairingFilePath": pairingPath,
        @"ddiPath": stikDir,
        @"timeout": @300,
        @"targetPID": @(pid),
        @"pid": @(pid),
    } mutableCopy];
    if (script.length) {
        payload[@"script"] = script;
        payload[@"forceScript"] = @(force);
    }
    // The helper runs in the LiveProcess sandbox: hand it read-write
    // sandbox-extension tokens for the pairing file and the StikJIT dir
    // (the same mechanism the sample's payload contract consumes).
    NSMutableArray *tokens = [NSMutableArray array];
    char *pairingToken = sandbox_extension_issue_file(pairingPath.fileSystemRepresentation, "com.apple.app-sandbox.read-write");
    if (pairingToken) {
        payload[@"sandboxExtension"] = [NSString stringWithUTF8String:pairingToken];
        [tokens addObject:payload[@"sandboxExtension"]];
        free(pairingToken);
    }
    char *dirToken = sandbox_extension_issue_file(stikDir.fileSystemRepresentation, "com.apple.app-sandbox.read-write");
    if (dirToken) {
        [tokens addObject:[NSString stringWithUTF8String:dirToken]];
        free(dirToken);
    }
    if (tokens.count) {
        payload[@"sandboxExtensions"] = tokens;
    }
    NSExtensionItem *item = [NSExtensionItem new];
    item.userInfo = payload;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lcStikJITLiveExtensions = [NSMutableSet set];
    });
    @synchronized (lcStikJITLiveExtensions) {
        [lcStikJITLiveExtensions addObject:extension];
    }
    extension.requestInterruptionBlock = ^(NSUUID *uuid) {
        @synchronized (lcStikJITLiveExtensions) {
            [lcStikJITLiveExtensions removeObject:extension];
        }
    };
    [extension beginExtensionRequestWithInputItems:@[item] completion:^(NSUUID *requestIdentifier) {
        if (completion) completion(requestIdentifier != nil);
    }];
}

+ (void)lcAttachJITForPID:(pid_t)pid appName:(NSString *)appName script:(NSString *)script completion:(void(^)(BOOL success, NSString *message))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        void (^finish)(BOOL, NSString *) = ^(BOOL success, NSString *message) {
            [self lcRecordJITResultForApp:appName success:success];
            if (completion) completion(success, message);
        };
        if ([self lcIsProcessDebugged:pid]) {
            finish(YES, @"JIT is already enabled.");
            return;
        }
        if (![self lcStikJITHeadlessAvailable]) {
            finish(NO, @"Built-in StikJIT frameworks are missing.");
            return;
        }
        if (![self lcStikJITPairingAvailable]) {
            finish(NO, @"Pairing file not found. Generate a pairing file in the built-in StikDebug first.");
            return;
        }
        NSString *scriptValue = script.length ? script : [self lcAutoJITScriptForAppName:appName];
        BOOL force = script.length > 0;
        [self lcSpawnStikJITOperation:@"enableJIT" targetPID:pid script:scriptValue forceScript:force completion:^(BOOL spawned) {
            if (!spawned) {
                finish(NO, @"Failed to start the built-in StikJIT helper.");
                return;
            }
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                // First run may download and mount the DDI; allow up to
                // 4 minutes before giving up. Ground truth is csops.
                for (int i = 0; i < 960; i++) {
                    if ([self lcIsProcessDebugged:pid]) {
                        finish(YES, @"JIT enabled (built-in StikJIT).");
                        return;
                    }
                    usleep(250 * 1000);
                }
                finish(NO, @"Built-in StikJIT attach timed out.");
            });
        }];
    });
}

+ (void)lcRecordJITResultForApp:(NSString *)appName success:(BOOL)success {
    NSUserDefaults *group = [[NSUserDefaults alloc] initWithSuiteName:[self appGroupID]];
    [group setObject:@{
        @"app": appName ?: @"",
        @"success": @(success),
        @"ts": @([[NSDate date] timeIntervalSince1970]),
    } forKey:@"LCDuoJITLastResult"];
}

+ (NSDictionary *)lcLastJITResult {
    NSUserDefaults *group = [[NSUserDefaults alloc] initWithSuiteName:[self appGroupID]];
    return [group dictionaryForKey:@"LCDuoJITLastResult"];
}

+ (void)lcGuestTriggerJITAttachWithScript:(NSString *)script {
    if (lcStikJITAttachInFlight) {
        return;
    }
    if ([self lcIsProcessDebugged:getpid()]) {
        return;
    }
    lcStikJITAttachInFlight = YES;
    [self lcAttachJITForPID:getpid() appName:lcStikJITGuestAppName script:script completion:^(BOOL success, NSString *message) {
        lcStikJITAttachInFlight = NO;
    }];
}

static void lcStikJITPokeCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    NSUserDefaults *group = [[NSUserDefaults alloc] initWithSuiteName:[LCSharedUtils appGroupID]];
    NSDictionary *poke = [group dictionaryForKey:@"LCDuoJITPoke"];
    NSTimeInterval ts = [poke[@"ts"] doubleValue];
    if (ts <= 0 || ([[NSDate date] timeIntervalSince1970] - ts) > 30) {
        return; // stale poke
    }
    if (ts - lcStikJITLastPokeHandled < 3 && lcStikJITLastPokeHandled > 0) {
        return; // debounce duplicate delivery
    }
    NSNumber *targetPID = poke[@"pid"];
    if (targetPID && targetPID.intValue != getpid()) {
        return; // addressed to another guest
    }
    if (!targetPID) {
        // Unaddressed poke (dock button): only the frontmost guest acts.
        // Minimized multitask guests sit in an inactive/background state.
        id app = [NSClassFromString(@"UIApplication") performSelector:@selector(sharedApplication)];
        NSInteger state = [[app valueForKey:@"applicationState"] integerValue];
        if (state != 0) { // UIApplicationStateActive == 0
            return;
        }
    }
    lcStikJITLastPokeHandled = ts;
    NSString *script = poke[@"script"];
    [LCSharedUtils lcGuestTriggerJITAttachWithScript:script.length ? script : nil];
}

+ (void)lcMarkJITAutoAttachWithScript:(NSString *)script {
    NSUserDefaults *group = [[NSUserDefaults alloc] initWithSuiteName:[self appGroupID]];
    NSMutableDictionary *flag = [@{@"ts": @([[NSDate date] timeIntervalSince1970])} mutableCopy];
    if (script.length) {
        flag[@"script"] = script;
    }
    [group setObject:flag forKey:@"LCDuoJITAutoAttach"];
    [group synchronize];
}

+ (void)lcPokeJITAttachForPID:(pid_t)pid script:(NSString *)script {
    NSUserDefaults *group = [[NSUserDefaults alloc] initWithSuiteName:[self appGroupID]];
    NSMutableDictionary *poke = [@{@"ts": @([[NSDate date] timeIntervalSince1970])} mutableCopy];
    if (pid > 0) {
        poke[@"pid"] = @(pid);
    }
    if (script.length) {
        poke[@"script"] = script;
    }
    [group setObject:poke forKey:@"LCDuoJITPoke"];
    [group synchronize];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.kdt.livecontainer.duo.jitpoke"), NULL, NULL, true);
}

+ (void)lcGuestPrepareJITSupport:(NSString *)appName {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lcStikJITGuestAppName = [appName copy];
        // Darwin poke observer: the host (jitLaunch / dock buttons) asks
        // this guest to self-attach.
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, lcStikJITPokeCallback, CFSTR("com.kdt.livecontainer.duo.jitpoke"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        // Launch flag: LCAppModel.runApp marks JIT-needed launches whose
        // enabler is StikJIT/StikJITLC; self-attach as early as possible.
        NSUserDefaults *group = [[NSUserDefaults alloc] initWithSuiteName:[self appGroupID]];
        NSDictionary *flag = [group dictionaryForKey:@"LCDuoJITAutoAttach"];
        NSTimeInterval ts = [flag[@"ts"] doubleValue];
        if (ts > 0 && ([[NSDate date] timeIntervalSince1970] - ts) < 120) {
            [group removeObjectForKey:@"LCDuoJITAutoAttach"];
            NSString *script = flag[@"script"];
            [self lcGuestTriggerJITAttachWithScript:script.length ? script : nil];
        }
    });
}
@end
