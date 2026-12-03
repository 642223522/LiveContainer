@import Foundation;

@interface LCSharedUtils : NSObject
+ (NSString*) teamIdentifier;
+ (NSString *)appGroupID;
+ (NSURL*) appGroupPath;
+ (NSString *)certificatePassword;
+ (BOOL)launchToGuestAppWithClassicMode:(NSUInteger)classicMode;
+ (BOOL)launchToGuestAppWithURL:(NSURL *)url;
+ (void)setWebPageUrlForNextLaunch:(NSString*)urlString;
+ (BOOL)isLCSchemeInUse:(NSString*)lc;
+ (NSString*)getContainerUsingLCSchemeWithFolderName:(NSString*)folderName;
+ (void)setContainerUsingByLC:(NSString*)lc folderName:(NSString*)folderName auditToken:(uint64_t)val57;
+ (void)moveSharedAppFolderBack;
+ (NSBundle*)findBundleWithBundleId:(NSString*)bundleId isSharedAppOut:(bool*)isSharedAppOut;
+ (void)dumpPreferenceToPath:(NSString*)plistLocationTo dataUUID:(NSString*)dataUUID;
+ (NSString*)findDefaultContainerWithBundleId:(NSString*)bundleId;
+ (NSArray<NSString*>*)lcUnorderedUrlSchemes;
+ (NSArray<NSString*>*)lcUrlSchemes;
// duo v24: built-in StikJIT headless attach (route A: StikJITHeadless
// payload driven through the upstream LiveProcess customPayload channel)
+ (BOOL)lcStikJITHeadlessAvailable;
+ (BOOL)lcStikJITPairingAvailable;
+ (BOOL)lcSyncStikJITAssets;
+ (NSString *)lcAutoJITScriptForAppName:(NSString *)appName;
+ (BOOL)lcIsProcessDebugged:(pid_t)pid;
+ (void)lcAttachJITForPID:(pid_t)pid appName:(NSString *)appName script:(NSString *)script completion:(void(^)(BOOL success, NSString *message))completion;
+ (void)lcRecordJITResultForApp:(NSString *)appName success:(BOOL)success;
+ (NSDictionary *)lcLastJITResult;
+ (void)lcGuestPrepareJITSupport:(NSString *)appName;
// Host-side triggers consumed by lcGuestPrepareJITSupport in the guest:
// mark the next JIT-needed multitask launch for bootstrap self-attach,
// and poke a running guest (by PID, or pid <= 0 for the frontmost one)
// to self-attach now.
+ (void)lcMarkJITAutoAttachWithScript:(NSString *)script;
+ (void)lcPokeJITAttachForPID:(pid_t)pid script:(NSString *)script;
@end
