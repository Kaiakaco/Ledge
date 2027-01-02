// On a Mac that lets programs press keys, such as GitHub's: "Screenshot an area" really starts a
// selection, with the Mac's own shortcut on, off, or moved to other keys.
#include "../Sources/actions.m"
#include <dlfcn.h>

void *system_symbol(const char *library, const char *name) {
  void *lib = dlopen(library, RTLD_LAZY);
  return lib ? dlsym(lib, name) : NULL;
}
void press_key(CGKeyCode code, CGEventFlags flags) {
  for (int down = 1; down >= 0; down--) {
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, code, down);
    CGEventSetFlags(e, flags);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
  }
}

int main(void) {
  bool (*is_on)(int) = system_symbol(WINDOW_SERVER, "CGSIsSymbolicHotKeyEnabled");
  int (*switch_it)(int, bool) = system_symbol(WINDOW_SERVER, "CGSSetSymbolicHotKeyEnabled");
  int (*keys)(int, unichar *, CGKeyCode *, uint32_t *) = system_symbol(WINDOW_SERVER, "CGSGetSymbolicHotKeyValue");
  int (*set_keys)(int, unichar, CGKeyCode, uint32_t) = system_symbol(WINDOW_SERVER, "CGSSetSymbolicHotKeyValue");
  if (!is_on || !switch_it || !keys || !set_keys) return puts("the shortcut functions are gone"), 1;
  int bad = 0;
  static const char *const WHAT[] = {"on", "off", "on other keys"};
  for (int i = 0; i < 3; i++) {
    if (i == 2) set_keys(SELECT_AREA, '9', 25, kCGEventFlagMaskCommand | kCGEventFlagMaskControl);
    switch_it(SELECT_AREA, i != 1);
    action_run(ACT_SCREENSHOT_AREA);
    sleep(3);
    bool selecting = system("ps -axo command | grep -v grep | grep -q 'screencapture .*selection'") == 0;
    bool kept = is_on(SELECT_AREA) == (i != 1);
    printf("%s shortcut %s: %s, setting %s\n", selecting && kept ? "ok  " : "FAIL", WHAT[i], selecting ? "selecting" : "nothing", kept ? "kept" : "CHANGED");
    bad += !(selecting && kept);
    press_key(53, 0);  // Escape
    system("pkill -x screencapture; pkill screencaptureui; sleep 1");
  }
  set_keys(SELECT_AREA, '4', 21, kCGEventFlagMaskCommand | kCGEventFlagMaskShift);
  return bad;
}
