// Ledge: the edges of the trackpad as controls. This file starts it, looks after the Accessibility
// permission and ties the parts together.
#import "ledge.h"

#import <ServiceManagement/ServiceManagement.h>
#include <dlfcn.h>
#include <signal.h>
#include <sys/mount.h>
#include <sys/utsname.h>
#include <time.h>

double now(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }

void *system_symbol(const char *library, const char *name) {
  void *lib = dlopen(library, RTLD_LAZY);
  return lib && name ? dlsym(lib, name) : lib;
}

// ---------- Accessibility ----------

static bool gTrusted;  // as last seen; main thread

bool app_trusted(void) { return gTrusted; }

// Holding the pointer, dropping stray clicks, pressing keys and moving windows all need it. macOS
// says nothing reliable when it changes, so while it is missing (and only then) Ledge looks again.
static void look_at_trust(void) {
  static bool waiting;
  bool trusted = AXIsProcessTrusted();
  if (trusted && !gTrusted) {
    trusted = output_install_tap();
    NSLog(@"Accessibility is granted%s", trusted ? "" : ", but macOS refused the event tap");
  }
  if (trusted != gTrusted) {
    gTrusted = trusted;
    ui_access_changed();
  }
  if (gTrusted || waiting) return;
  waiting = true;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    waiting = false;
    look_at_trust();
  });
}

static void ask_for_trust(void) {
  NSDictionary *ask = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt : @YES};
  if (AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)ask)) return;
  NSString *pane = @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility";
  [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:pane]];
}

// After an update macOS still lists the old Ledge: switched on, and no use to the new one. Clearing
// that entry first, once for each build, makes the switch in System Settings mean this Ledge.
void app_request_trust(void) {
  if (AXIsProcessTrusted()) {
    look_at_trust();
    return;
  }
  NSString *file = NSBundle.mainBundle.executablePath;
  NSString *build = [NSFileManager.defaultManager attributesOfItemAtPath:file error:NULL].fileModificationDate.description;
  NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
  if (build && ![build isEqual:[d stringForKey:@"access_asked_by"]]) {
    [d setObject:build forKey:@"access_asked_by"];
    NSArray *clear = @[ @"/usr/bin/tccutil", @"reset", @"Accessibility", NSBundle.mainBundle.bundleIdentifier ];
    if (run_program(clear, -1, -1, ^(bool worked) { (void)worked; dispatch_async(dispatch_get_main_queue(), ^{ ask_for_trust(); }); })) return;
  }
  ask_for_trust();
}

// ---------- settings ----------

void app_settings_changed(Settings before, Settings after) {
  if (before.enabled && !after.enabled) input_let_go();
  windows_settings_changed();
  ui_settings_changed();
}

// ---------- opening at login ----------

static NSURL *launch_agent(void) {
  NSString *name = [NSBundle.mainBundle.bundleIdentifier stringByAppendingString:@".plist"];
  return [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:[@"Library/LaunchAgents/" stringByAppendingString:name]]];
}

bool app_login_item(void) {
  return SMAppService.mainAppService.status == SMAppServiceStatusEnabled ||
         [NSFileManager.defaultManager fileExistsAtPath:launch_agent().path];
}

void app_set_login_item(bool on) {
  NSError *error;
  SMAppService *me = SMAppService.mainAppService;
  [NSFileManager.defaultManager removeItemAtURL:launch_agent() error:NULL];
  if (!on) {
    [me unregisterAndReturnError:NULL];
    return;
  }
  if ([me registerAndReturnError:&error]) return;
  // macOS can refuse that for an app without a developer's signature. The older way still works.
  NSLog(@"open at login: %@; using a launch agent", error.localizedDescription);
  NSDictionary *agent = @{
    @"Label" : NSBundle.mainBundle.bundleIdentifier,
    @"ProgramArguments" : @[ NSBundle.mainBundle.executablePath, @"--login" ],
    @"RunAtLoad" : @YES,
    @"ProcessType" : @"Interactive",
  };
  NSURL *folder = launch_agent().URLByDeletingLastPathComponent;
  [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  if (![agent writeToURL:launch_agent() error:&error]) NSLog(@"launch agent: %@", error.localizedDescription);
}

// ---------- Brink ----------

static NSArray<NSRunningApplication *> *brinks(void) {
  return [NSRunningApplication runningApplicationsWithBundleIdentifier:@"in.zerowing.brink"];
}

bool app_brink_runs(void) { return brinks().count > 0; }

void app_quit_brink(void) {
  for (NSRunningApplication *a in brinks()) [a terminate];
}

// ---------- installing ----------

bool app_ask(NSString *title, NSString *text, NSString *yes, NSString *no) {
  NSAlert *alert = [NSAlert new];
  alert.messageText = title;
  alert.informativeText = text;
  [alert addButtonWithTitle:yes];
  if (no) [alert addButtonWithTitle:no];
  [NSApp activateIgnoringOtherApps:YES];
  return [alert runModal] == NSAlertFirstButtonReturn;
}

// Opened from the disk image, or from a download, which macOS runs from a temporary place. Either
// way it can't stay there: both are read-only and go away.
static bool needs_installing(void) {
  NSString *path = NSBundle.mainBundle.bundlePath;
  struct statfs volume;
  return ![path hasPrefix:@"/Applications/"] && statfs(path.fileSystemRepresentation, &volume) == 0 &&
         (volume.f_flags & MNT_RDONLY);
}

static NSArray<NSRunningApplication *> *other_copies(void) {
  NSMutableArray *all = [NSMutableArray new];
  for (NSRunningApplication *a in
       [NSRunningApplication runningApplicationsWithBundleIdentifier:NSBundle.mainBundle.bundleIdentifier])
    if (a.processIdentifier != getpid() && !a.terminated) [all addObject:a];
  return all;
}

static void quit_other_copies(void) {
  for (NSRunningApplication *a in other_copies()) [a terminate];
  for (int i = 0; i < 40 && other_copies().count; i++)
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
}

// Opens the installed copy once this one has quit. By now you have told macOS that this very app may
// open; without the mark of a download on the other copy, it doesn't ask all over again.
static void continue_with(NSURL *copy) {
  NSString *script = @"while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.2; done; "
                      "/usr/bin/xattr -dr com.apple.quarantine \"$1\"; /usr/bin/open \"$1\"";
  NSString *me = [NSString stringWithFormat:@"%d", getpid()];
  if (!run_program(@[ @"/bin/sh", @"-c", script, me, copy.path ], -1, -1, nil)) [NSWorkspace.sharedWorkspace openURL:copy];
}

// Puts `app` at `to`. Whatever goes wrong, a Ledge that was there before stays. Returns what did.
static NSString *install(NSURL *app, NSURL *to) {
  NSFileManager *files = NSFileManager.defaultManager;
  NSURL *folder = to.URLByDeletingLastPathComponent, *fresh = [folder URLByAppendingPathComponent:@".Ledge-new.app"];
  NSError *error;
  [files createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  [files removeItemAtURL:fresh error:NULL];
  if (![files copyItemAtURL:app toURL:fresh error:&error]) return error.localizedDescription;
  if ([files fileExistsAtPath:to.path]) {
    bool ledge = [[NSBundle bundleWithURL:to].bundleIdentifier isEqual:NSBundle.mainBundle.bundleIdentifier];
    if (ledge) quit_other_copies();
    if (!ledge || ![files trashItemAtURL:to resultingItemURL:NULL error:&error]) {
      [files removeItemAtURL:fresh error:NULL];
      return ledge ? error.localizedDescription : @"There is a different app called Ledge in your Applications folder.";
    }
  }
  return [files moveItemAtURL:fresh toURL:to error:&error] ? nil : error.localizedDescription;
}

static void offer_to_install(void) {
  NSFileManager *files = NSFileManager.defaultManager;
  // Without an administrator's rights, in their own Applications folder.
  NSString *folder = [files isWritableFileAtPath:@"/Applications"] ? @"/Applications"
                                                                   : [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"];
  NSURL *to = [NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Ledge.app"]];
  NSString *program = @"Contents/MacOS/Ledge";  // signed, and the signature covers the rest of the app
  if (![files contentsEqualAtPath:[to.path stringByAppendingPathComponent:program]
                          andPath:[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:program]]) {
    if (!app_ask(@"Install Ledge?", @"This puts Ledge in your Applications folder and opens it.", @"Install", @"Quit")) return;
    NSString *wrong = install(NSBundle.mainBundle.bundleURL, to);
    if (wrong) {
      app_ask(@"Ledge couldn’t install itself",
          [wrong stringByAppendingString:@"\n\nYou can also drag Ledge into your Applications folder yourself."], @"OK", nil);
      return;
    }
  }
  continue_with(to);
}

// ---------- updating ----------

NSString *app_replace_with(NSURL *app) {
  NSURL *here = NSBundle.mainBundle.bundleURL;
  NSString *wrong = install(app, here);
  if (wrong) return wrong;
  continue_with(here);
  [NSApp terminate:nil];
  return nil;
}

void app_offer_update(NSString *version) {
  NSString *title = [NSString stringWithFormat:@"Ledge %@ is ready", version];
  if (app_ask(title, @"Updating takes a few seconds, and your settings stay. Your Mac may ask you to switch on the permission for Ledge again.",
              @"Update", @"Later"))
    updates_install();
}

// ---------- diagnostics ----------

// Enough to see what works on a Mac and what doesn't. Nothing in it identifies the user.
NSString *app_diagnostics(void) {
  struct utsname u = {0};
  uname(&u);
  NSDictionary *info = NSBundle.mainBundle.infoDictionary;
  return [@[
    [NSString stringWithFormat:@"Ledge %@ on %@ (%s)", info[@"CFBundleShortVersionString"],
                               NSProcessInfo.processInfo.operatingSystemVersionString, u.machine],
    [NSString stringWithFormat:@"Accessibility: %@", AXIsProcessTrusted() ? @"granted" : @"missing"],
    [@"Event tap: " stringByAppendingString:output_status()],
    [@"Trackpads: " stringByAppendingString:input_status()],
    [@"Levels: " stringByAppendingString:levels_status()],
    [@"Media: " stringByAppendingString:media_status()],
  ] componentsJoinedByString:@"\n"];
}

// ---------- starting up ----------

@interface LedgeApp : NSObject <NSApplicationDelegate>
@end

@implementation LedgeApp {
  id<NSObject> _activity;
}

// Two copies would do every step twice. The one opened last stays: after an update, the other one is
// the old version. Of two that start together, the first gives way.
- (BOOL)givesWay {
  for (NSRunningApplication *a in other_copies())
    if (!a.finishedLaunching && a.processIdentifier > getpid()) return YES;
  quit_other_copies();
  return NO;
}

- (BOOL)openedAtLogin {
  if ([NSProcessInfo.processInfo.arguments containsObject:@"--login"]) return YES;
  NSAppleEventDescriptor *e = NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;
  return e.eventID == kAEOpenApplication && [e paramDescriptorForKeyword:keyAEPropData].enumCodeValue == keyAELaunchedAsLogInItem;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
  (void)note;
  BOOL by_hand = ![self openedAtLogin];
  if (needs_installing()) {
    offer_to_install();
    [NSApp terminate:nil];
    return;
  }
  if ([self givesWay]) {
    [NSApp terminate:nil];
    return;
  }
  // App Nap would make gestures sluggish. This keeps the Mac from napping Ledge, not from sleeping.
  _activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                           reason:@"Trackpad gestures"];
  settings_load();
  look_at_trust();
  ui_start();
  input_start();
  windows_settings_changed();
  updates_start();

  // macOS posts this when someone switches an app's access on or off. Access taken away while
  // Ledge runs has to be noticed too.
  [NSDistributedNotificationCenter.defaultCenter addObserverForName:@"com.apple.accessibility.api"
                                                             object:nil
                                                              queue:NSOperationQueue.mainQueue
                                                         usingBlock:^(NSNotification *n) {
                                                           (void)n;
                                                           [self lookSoon];
                                                         }];
  // The first time, the guide. Later, whoever opens Ledge by hand sees its panel rather than
  // nothing. At login it stays out of the way, unless it turns out that it can't work.
  NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"];
  NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
  bool updated = ![version isEqual:[d stringForKey:@"version_seen"]];
  [d setObject:version forKey:@"version_seen"];
  if (!settings_get().welcomed) {
    guide_open(true);
  } else if (updated) {
    guide_news();
  } else {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (by_hand ? 400 : 8000) * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      if (by_hand || !gTrusted) ui_open();
    });
  }
}

// The database changes a moment after the notification.
- (void)lookSoon {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ look_at_trust(); });
}

// Opening Ledge again in Finder opens its panel: the icon may be hidden behind the notch.
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
  (void)app;
  (void)visible;
  ui_open();
  return NO;
}

- (void)applicationWillTerminate:(NSNotification *)note {
  (void)note;
  input_let_go();
}
@end

int main(void) {
  signal(SIGPIPE, SIG_IGN);  // the media helper may end at any time
  @autoreleasepool {
    static LedgeApp *delegate;  // NSApplication doesn't keep it
    delegate = [LedgeApp new];
    NSApplication *app = NSApplication.sharedApplication;
    app.delegate = delegate;
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [app run];
  }
  return 0;
}
