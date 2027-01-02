// What a double-tap in a corner can do, apart from the media keys.
#import "ledge.h"

#import <CoreAudio/CoreAudio.h>

#include <fcntl.h>
#include <spawn.h>
#include <sys/wait.h>

extern char **environ;

pid_t run_program(NSArray<NSString *> *command, int in, int out, void (^ended)(bool worked)) {
  char *argv[16] = {NULL};
  for (NSUInteger i = 0; i < command.count && i < 15; i++) argv[i] = (char *)command[i].UTF8String;
  posix_spawn_file_actions_t files;
  posix_spawn_file_actions_init(&files);
  if (in >= 0) {
    posix_spawn_file_actions_adddup2(&files, in, 0);
  } else {
    posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0);
  }
  if (out >= 0) {
    posix_spawn_file_actions_adddup2(&files, out, 1);
  } else {
    posix_spawn_file_actions_addopen(&files, 1, "/dev/null", O_WRONLY, 0);
  }
  posix_spawn_file_actions_addopen(&files, 2, "/dev/null", O_WRONLY, 0);
  posix_spawnattr_t attr;
  posix_spawnattr_init(&attr);
  // Nothing else of ours leaks into it, and it may outlive us: when an app quits, macOS can end what
  // is left in its process group, so a program gets a group of its own.
  posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP);
  pid_t pid = 0;
  int err = posix_spawn(&pid, argv[0], &files, &attr, argv, environ);
  posix_spawn_file_actions_destroy(&files);
  posix_spawnattr_destroy(&attr);
  if (err) {
    NSLog(@"%@ didn't start: %s", command.firstObject, strerror(err));
    return 0;
  }
  // Collected when it ends, so none stays behind as a zombie.
  dispatch_source_t end = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid, DISPATCH_PROC_EXIT,
                                                 dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
  dispatch_source_set_event_handler(end, ^{
    int status = -1;
    bool worked = waitpid(pid, &status, 0) == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0;
    dispatch_source_cancel(end);
    if (ended) ended(worked);
  });
  dispatch_resume(end);
  return pid;
}

// Mission Control and its relatives belong to the Dock, which listens for these.
static void tell_dock(CFStringRef what) {
  void (*send)(CFStringRef, void *) = system_symbol(
      "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", "CoreDockSendNotification");
  if (send) {
    send(what, NULL);
  } else {
    run_program(@[ @"/usr/bin/open", @"-a", @"Mission Control" ], -1, -1, nil);
  }
}

static void sleep_display(void) { run_program(@[ @"/usr/bin/pmset", @"displaysleepnow" ], -1, -1, nil); }

static void lock_screen(void) {
  int (*lock)(void) = system_symbol("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login",
                                    "SACLockScreenImmediate");
  if (lock) {
    lock();
  } else {
    sleep_display();  // this locks too, when a password is required after sleep
  }
}

// ---------- microphone ----------

static bool mic_get(AudioObjectID mic, AudioObjectPropertyAddress a, void *value) {
  UInt32 size = 4;
  return AudioObjectHasProperty(mic, &a) && !AudioObjectGetPropertyData(mic, &a, 0, NULL, &size, value);
}

static bool mic_set(AudioObjectID mic, AudioObjectPropertyAddress a, const void *value) {
  return !AudioObjectSetPropertyData(mic, &a, 0, NULL, 4, value);
}

// Uses the microphone's mute switch if it has one; otherwise turns its level to zero and back.
static void toggle_mic(void) {
  static AudioObjectID saved_mic;
  static Float32 saved_level;
  AudioObjectPropertyAddress input = {kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal,
                                      kAudioObjectPropertyElementMain};
  AudioObjectID mic = 0;
  if (!mic_get(kAudioObjectSystemObject, input, &mic) || !mic) return;

  AudioObjectPropertyAddress mute = {kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput,
                                     kAudioObjectPropertyElementMain};
  UInt32 muted = 0;
  if (mic_get(mic, mute, &muted)) {
    muted = !muted;
    if (mic_set(mic, mute, &muted)) return;
  }
  // The level sits on the main element, or on each channel.
  Float32 level = -1, v;
  for (UInt32 e = 0; e < 3; e++) {
    AudioObjectPropertyAddress a = {kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, e};
    if (level < 0 && mic_get(mic, a, &v)) level = v;
  }
  if (level < 0) return;
  Float32 to = 0;
  if (level > 0.001f) {
    saved_mic = mic;
    saved_level = level;
  } else {
    to = saved_mic == mic && saved_level > 0.001f ? saved_level : 0.75f;
  }
  for (UInt32 e = 0; e < 3; e++) {
    AudioObjectPropertyAddress a = {kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, e};
    if (mic_get(mic, a, &v)) mic_set(mic, a, &to);
  }
}

#define TOOLBAR @[ @"/usr/bin/open", @"-b", @"com.apple.screenshot.launcher" ]
#define WINDOW_SERVER "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
#define SELECT_AREA 30  // the Mac's own shortcut for it, normally Command-Shift-4

// Goes through the Mac's own shortcut, as that needs no permission to record the screen. Someone may
// have given it other keys, or switched it off, often for another screenshot app. Then it is
// switched on for a moment.
static void screenshot_area(void) {
  bool (*is_on)(int) = system_symbol(WINDOW_SERVER, "CGSIsSymbolicHotKeyEnabled");
  int (*switch_it)(int, bool) = system_symbol(WINDOW_SERVER, "CGSSetSymbolicHotKeyEnabled");
  int (*keys)(int, unichar *, CGKeyCode *, uint32_t *) = system_symbol(WINDOW_SERVER, "CGSGetSymbolicHotKeyValue");
  // The tap that asked for this may still count as a click, and a click ends the selection.
  usleep(350000);
  unichar letter;
  CGKeyCode code = 21;
  uint32_t flags = kCGEventFlagMaskCommand | kCGEventFlagMaskShift;
  if (!keys || keys(SELECT_AREA, &letter, &code, &flags) || code == 0xffff) {
    code = 21;
    flags = kCGEventFlagMaskCommand | kCGEventFlagMaskShift;
  }
  bool off = is_on && switch_it && !is_on(SELECT_AREA);
  if (off) {
    switch_it(SELECT_AREA, true);
    usleep(50000);
  }
  press_key(code, flags);
  usleep(700000);
  if (off) switch_it(SELECT_AREA, false);
  // Nothing came up after all: the toolbar can select an area too.
  run_program(@[ @"/usr/bin/pgrep", @"-x", @"screencapture" ], -1, -1, ^(bool there) {
    if (!there) run_program(TOOLBAR, -1, -1, nil);
  });
}

void action_run(CornerAction action) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ queue = dispatch_queue_create("ledge.actions", DISPATCH_QUEUE_SERIAL); });
  dispatch_async(queue, ^{
    @autoreleasepool {
      switch (action) {
        case ACT_MUTE_MIC: toggle_mic(); break;
        case ACT_MISSION_CONTROL: tell_dock(CFSTR("com.apple.expose.awake")); break;
        case ACT_APP_WINDOWS: tell_dock(CFSTR("com.apple.expose.front.awake")); break;
        case ACT_SHOW_DESKTOP: tell_dock(CFSTR("com.apple.showdesktop.awake")); break;
        case ACT_SPOTLIGHT: press_key(49, kCGEventFlagMaskCommand); break;  // Command-Space
        case ACT_SCREENSHOT: run_program(TOOLBAR, -1, -1, nil); break;
        case ACT_SCREENSHOT_AREA: screenshot_area(); break;
        case ACT_LOCK_SCREEN: lock_screen(); break;
        case ACT_SLEEP_DISPLAY: sleep_display(); break;
        case ACT_NONE:
        case ACT_MUTE:
        case ACT_PLAY_PAUSE:
        case ACT_NEXT_TRACK:  // the engine sends these as keys
        case ACT_COUNT: break;
      }
    }
  });
}
