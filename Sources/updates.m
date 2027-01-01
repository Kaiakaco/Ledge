// Looks on GitHub once a day for a newer Ledge, and puts it in place when you say so. This is the
// only time Ledge goes online, and it can be switched off. Main thread, apart from the waiting.
#import "ledge.h"

#define LATEST @"https://api.github.com/repos/Kaiakaco/Ledge/releases/latest"
#define PAGE @"https://github.com/Kaiakaco/Ledge/releases/latest"
#define FILES @"https://github.com/Kaiakaco/Ledge/releases/download/"  // nothing is taken from anywhere else
#define FILE_NAME @"Ledge-update.zip"
#define DAY 86400.0

static NSString *gVersion;  // newer than this one, or nil
static NSURL *gFile;
static bool gBusy;

NSString *updates_ready(void) { return gVersion; }
bool updates_busy(void) { return gBusy; }

static NSString *version_of(NSBundle *app) { return [app objectForInfoDictionaryKey:@"CFBundleShortVersionString"]; }

static bool newer(NSString *version) {
  return version.length && [version compare:version_of(NSBundle.mainBundle) ?: @"" options:NSNumericSearch] == NSOrderedDescending;
}

// `done` gets nil if there was no good answer. Main thread.
static void fetch(NSURL *url, void (^done)(NSData *)) {
  NSURLRequest *ask = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
  [[NSURLSession.sharedSession dataTaskWithRequest:ask
                                 completionHandler:^(NSData *data, NSURLResponse *answer, NSError *error) {
                                   bool good = !error && [answer isKindOfClass:NSHTTPURLResponse.class] &&
                                               ((NSHTTPURLResponse *)answer).statusCode == 200;
                                   dispatch_async(dispatch_get_main_queue(), ^{ done(good ? data : nil); });
                                 }] resume];
}

// ---------- looking ----------

static bool understand(NSData *data) {
  NSDictionary *latest = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
  if (![latest isKindOfClass:NSDictionary.class]) return false;
  NSString *tag = latest[@"tag_name"];
  NSArray *files = latest[@"assets"];
  if (![tag isKindOfClass:NSString.class] || ![files isKindOfClass:NSArray.class]) return false;
  NSString *version = [tag hasPrefix:@"v"] ? [tag substringFromIndex:1] : tag;
  gVersion = nil;
  if (!newer(version)) return true;
  for (NSDictionary *file in files) {
    if (![file isKindOfClass:NSDictionary.class] || ![file[@"name"] isEqual:FILE_NAME]) continue;
    NSString *url = file[@"browser_download_url"];
    if (![url isKindOfClass:NSString.class] || ![url hasPrefix:FILES]) continue;
    gFile = [NSURL URLWithString:url];
    if (gFile) gVersion = version;
  }
  return true;
}

void updates_check(void (^done)(NSString *says)) {
  fetch([NSURL URLWithString:LATEST], ^(NSData *data) {
    bool understood = understand(data);
    if (understood) [NSUserDefaults.standardUserDefaults setObject:NSDate.date forKey:@"updates_checked"];
    if (!done) return;
    done(!understood ? @"Couldn’t Check Now" : gVersion ? [NSString stringWithFormat:@"Ledge %@ Is Ready", gVersion] : @"Ledge Is Up to Date");
  });
}

// What nobody asked for: at most once a day, and each version is offered once.
static void look_by_itself(void) {
  if (!settings_get().updates || gBusy) return;
  NSDate *last = [NSUserDefaults.standardUserDefaults objectForKey:@"updates_checked"];
  if ([last isKindOfClass:NSDate.class] && fabs(last.timeIntervalSinceNow) < DAY * 0.8) return;
  updates_check(^(NSString *says) {
    (void)says;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (!gVersion || [gVersion isEqual:[d stringForKey:@"updates_offered"]]) return;
    [d setObject:gVersion forKey:@"updates_offered"];
    app_offer_update(gVersion);
  });
}

void updates_start(void) {
  static NSBackgroundActivityScheduler *daily;  // macOS picks a moment when the Mac is awake anyway
  daily = [[NSBackgroundActivityScheduler alloc] initWithIdentifier:@"local.ledge.updates"];
  daily.repeats = YES;
  daily.interval = DAY;
  daily.qualityOfService = NSQualityOfServiceUtility;
  [daily scheduleWithBlock:^(NSBackgroundActivityCompletionHandler finished) {
    dispatch_async(dispatch_get_main_queue(), ^{ look_by_itself(); });
    finished(NSBackgroundActivityResultFinished);
  }];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ look_by_itself(); });
}

// ---------- installing ----------

static void finish(NSString *folder, NSString *wrong) {
  [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
  gBusy = false;
  if (!wrong) return;
  NSLog(@"update: %@", wrong);
  if (app_ask(@"Ledge couldn’t update itself", [wrong stringByAppendingString:@"\n\nYou can download the new version instead."],
              @"Open Download Page", @"Cancel"))
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:PAGE]];
}

// Only a whole, undamaged and newer Ledge takes the place of this one.
static void replace_with(NSURL *app, NSString *folder) {
  NSBundle *fresh = [NSBundle bundleWithURL:app];
  if (![fresh.bundleIdentifier isEqual:NSBundle.mainBundle.bundleIdentifier] || !newer(version_of(fresh))) {
    finish(folder, @"The download isn’t a newer Ledge.");
    return;
  }
  pid_t checking = run_program(@[ @"/usr/bin/codesign", @"--verify", @"--deep", @"--strict", app.path ], -1, -1, ^(bool worked) {
    dispatch_async(dispatch_get_main_queue(), ^{
      finish(folder, worked ? app_replace_with(app) : @"The download is damaged.");
    });
  });
  if (!checking) finish(folder, @"The download couldn’t be checked.");
}

void updates_install(void) {
  if (gBusy || !gVersion) return;
  gBusy = true;
  NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
  NSString *zip = [folder stringByAppendingPathComponent:FILE_NAME];
  NSURL *app = [NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Ledge.app"]];
  fetch(gFile, ^(NSData *data) {
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    if (!data || ![data writeToFile:zip atomically:YES]) {
      finish(folder, @"The download didn’t work.");
      return;
    }
    pid_t unpacking = run_program(@[ @"/usr/bin/ditto", @"-x", @"-k", zip, folder ], -1, -1, ^(bool worked) {
      dispatch_async(dispatch_get_main_queue(), ^{
        if (worked) {
          replace_with(app, folder);
        } else {
          finish(folder, @"The download is damaged.");
        }
      });
    });
    if (!unpacking) finish(folder, @"The download couldn’t be opened.");
  });
}
