// External monitor brightness over DDC/CI on Apple silicon, through IOAVService: the same route
// BetterDisplay, MonitorControl and m1ddc take. Ported from Brink 1.0.11's ddc.rs.
//
// Everything here runs on the levels queue. Writes go to a queue of their own that only ever sends
// the newest level, since each one takes about 20 ms.
#import "ledge.h"

#import <IOKit/IOKitLib.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <unistd.h>

// The bottom of the slide dims in software once the monitor is at its own 0, which is only its
// dimmest backlight. At the very bottom the picture keeps this much light.
#define SOFT 0.25f
#define DIMMEST 0.12f
#define STALE 3.0    // seconds after which the monitor is read again: its own buttons may have moved it
#define DEAF 30.0    // seconds before a monitor that didn't answer is asked again
#define BRIGHTNESS 0x10

#if defined(__arm64__)

typedef CFTypeRef IOAVServiceRef;
static IOAVServiceRef (*av_create)(CFAllocatorRef, io_service_t);
static IOReturn (*av_read)(IOAVServiceRef, uint32_t chip, uint32_t offset, void *, uint32_t size);
static IOReturn (*av_write)(IOAVServiceRef, uint32_t chip, uint32_t offset, const void *, uint32_t size);

enum { MAX_MONITORS = 8, GAMMA = 256 };

typedef struct {
  bool known;
  uint32_t vendor, product, serial;
} Identity;

typedef struct {
  IOAVServiceRef service;
  Identity identity;
} Monitor;

typedef struct {
  CGDirectDisplayID id;
  Identity identity;
  int monitor;  // index in gMonitors, or -1
  bool read;
  uint16_t now, max;
  double read_at, deaf_until;
  float factor;  // software dimming, 1: none
  float *gamma;  // the display's own table (red, green, blue), kept while it is dimmed
  uint32_t gamma_size;
} Screen;

static Monitor gMonitors[MAX_MONITORS];
static int gMonitorCount;
static Screen gScreens[MAX_MONITORS];
static int gScreenCount = -1;  // -1: never looked
static double gLookedAt;
static atomic_bool gRescan;    // a write failed: the service may belong to a monitor that's gone

// ---------- the wire ----------

static uint8_t checksum(const uint8_t *p, int n) {
  uint8_t c = 0x6E ^ 0x51;
  for (int i = 0; i < n; i++) c ^= p[i];
  return c;
}

static bool vcp_read(IOAVServiceRef service, uint8_t code, uint16_t *value, uint16_t *max) {
  uint8_t ask[4] = {0x82, 0x01, code};
  ask[3] = checksum(ask, 3);
  for (int attempt = 0; attempt < 3; attempt++) {
    usleep(10000);
    if (av_write(service, 0x37, 0x51, ask, sizeof ask)) continue;
    usleep(50000);
    uint8_t r[12] = {0};
    if (av_read(service, 0x37, 0x51, r, sizeof r)) continue;
    // 2: a reply, 0: supported, then the code we asked about.
    if (r[2] != 0x02 || r[3] != 0x00 || r[4] != code) continue;
    *max = (uint16_t)(r[6] << 8 | r[7]);
    *value = (uint16_t)MIN(r[8] << 8 | r[9], *max);
    if (*max) return true;
  }
  return false;
}

static bool vcp_write(IOAVServiceRef service, uint8_t code, uint16_t value) {
  uint8_t p[6] = {0x84, 0x03, code, (uint8_t)(value >> 8), (uint8_t)value};
  p[5] = checksum(p, 5);
  bool sent = false;
  for (int i = 0; i < 2; i++) {  // twice: some monitors miss the first one
    usleep(10000);
    sent |= !av_write(service, 0x37, 0x51, p, sizeof p);
  }
  return sent;
}

static os_unfair_lock gNewestLock = OS_UNFAIR_LOCK_INIT;
static struct {
  id service;  // retained while the write waits
  uint16_t value;
} gNewest;

static void send_newest(void *unused) {
  (void)unused;
  os_unfair_lock_lock(&gNewestLock);
  id service = gNewest.service;
  uint16_t value = gNewest.value;
  gNewest.service = nil;
  os_unfair_lock_unlock(&gNewestLock);
  if (service && !vcp_write((__bridge IOAVServiceRef)service, BRIGHTNESS, value)) atomic_store(&gRescan, true);
}

static void send_level(IOAVServiceRef service, uint16_t value) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ queue = dispatch_queue_create("ledge.ddc", DISPATCH_QUEUE_SERIAL); });
  os_unfair_lock_lock(&gNewestLock);
  bool waiting = gNewest.service != nil;
  gNewest.service = (__bridge id)service;
  gNewest.value = value;
  os_unfair_lock_unlock(&gNewestLock);
  if (!waiting) dispatch_async_f(queue, NULL, send_newest);
}

// ---------- which monitor is which display ----------

static uint32_t number(CFDictionaryRef d, CFStringRef key) {
  CFTypeRef v = CFDictionaryGetValue(d, key);
  int64_t n = 0;
  if (v && CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue(v, kCFNumberSInt64Type, &n);
  return (uint32_t)n;
}

static Identity identity_of(io_object_t framebuffer) {
  Identity out = {0};
  CFTypeRef all = IORegistryEntryCreateCFProperty(framebuffer, CFSTR("DisplayAttributes"), NULL, 0);
  if (!all) return out;
  CFTypeRef product = CFGetTypeID(all) == CFDictionaryGetTypeID() ? CFDictionaryGetValue(all, CFSTR("ProductAttributes")) : NULL;
  if (product && CFGetTypeID(product) == CFDictionaryGetTypeID()) {
    out.known = true;
    out.product = number(product, CFSTR("ProductID"));
    out.serial = number(product, CFSTR("SerialNumber"));
    // "GSM" becomes the number CGDisplayVendorNumber reports: five bits a letter.
    CFTypeRef maker = CFDictionaryGetValue(product, CFSTR("ManufacturerID"));
    char name[8] = "";
    if (maker && CFGetTypeID(maker) == CFStringGetTypeID() &&
        CFStringGetCString(maker, name, sizeof name, kCFStringEncodingUTF8) && strlen(name) == 3)
      for (int i = 0; i < 3; i++) out.vendor = out.vendor << 5 | ((uint32_t)(name[i] - 64) & 31);
  }
  CFRelease(all);
  return out;
}

// Each framebuffer's attributes come just before the service that drives the same port.
static void find_monitors(void) {
  for (int i = 0; i < gMonitorCount; i++) CFRelease(gMonitors[i].service);
  gMonitorCount = 0;
  io_iterator_t iterator = 0;
  if (IORegistryEntryCreateIterator(IORegistryGetRootEntry(MACH_PORT_NULL), "IOService", kIORegistryIterateRecursively,
                                    &iterator))
    return;
  Identity last = {0};
  for (io_object_t entry; (entry = IOIteratorNext(iterator)); IOObjectRelease(entry)) {
    io_name_t kind = "";
    IOObjectGetClass(entry, kind);
    if (!strcmp(kind, "AppleCLCD2") || !strcmp(kind, "IOMobileFramebufferShim")) {
      Identity i = identity_of(entry);
      if (i.known) last = i;
    } else if (!strcmp(kind, "DCPAVServiceProxy") && gMonitorCount < MAX_MONITORS) {
      CFTypeRef where = IORegistryEntryCreateCFProperty(entry, CFSTR("Location"), NULL, 0);
      if (where && CFEqual(where, CFSTR("External"))) {
        IOAVServiceRef service = av_create(NULL, entry);
        if (service) gMonitors[gMonitorCount++] = (Monitor){service, last};
        last = (Identity){0};
      }
      if (where) CFRelease(where);
    }
  }
  IOObjectRelease(iterator);
}

static bool same_identity(const Identity *a, const Identity *b) {
  return a->known == b->known && a->vendor == b->vendor && a->product == b->product && a->serial == b->serial;
}

static bool matches(const Identity *m, const Identity *d) {
  return m->known && m->product == d->product && (!m->vendor || m->vendor == d->vendor) &&
         (!m->serial || !d->serial || m->serial == d->serial);
}

// Starts over when displays come or go. Not just by their ids: macOS can give a newly plugged-in
// monitor the id the last one had.
static void refresh(void) {
  CGDirectDisplayID ids[MAX_MONITORS];
  uint32_t n = 0;
  if (CGGetOnlineDisplayList(MAX_MONITORS, ids, &n)) return;
  // A monitor's service can appear a little after its display does: with none found, look again.
  bool look = atomic_exchange(&gRescan, false) || (int)n != gScreenCount ||
              (!gMonitorCount && now() - gLookedAt > DEAF);
  Identity found[MAX_MONITORS];
  for (uint32_t i = 0; i < n; i++) {
    found[i] = (Identity){true, CGDisplayVendorNumber(ids[i]), CGDisplayModelNumber(ids[i]), CGDisplaySerialNumber(ids[i])};
    look = look || gScreens[i].id != ids[i] || !same_identity(&gScreens[i].identity, &found[i]);
  }
  if (!look) return;
  gLookedAt = now();

  bool dimmed = false;
  for (int i = 0; i < gScreenCount; i++) {
    dimmed |= gScreens[i].gamma != NULL;
    free(gScreens[i].gamma);
  }
  if (dimmed) CGDisplayRestoreColorSyncSettings();  // it belonged to a layout that's gone
  find_monitors();
  int externals = 0, mapped = 0, external = -1;
  gScreenCount = (int)n;
  for (int i = 0; i < gScreenCount; i++) {
    Screen *s = &gScreens[i];
    *s = (Screen){.id = ids[i], .identity = found[i], .monitor = -1, .factor = 1};
    if (CGDisplayIsBuiltin(ids[i])) continue;
    externals++;
    external = i;
    for (int m = 0; m < gMonitorCount && s->monitor < 0; m++)
      if (matches(&gMonitors[m].identity, &s->identity)) s->monitor = m;
    mapped += s->monitor >= 0;
  }
  // One monitor and one external display: they're each other, whatever the registry says.
  if (!mapped && gMonitorCount == 1 && externals == 1) gScreens[external].monitor = 0;
}

// ---------- levels ----------

// The slide's level for a backlight at `hw` with software `factor` on top, and the other way.
static float joined(float hw, float factor) {
  if (hw <= 0 && factor < 1) return SOFT * fminf(fmaxf((factor - DIMMEST) / (1 - DIMMEST), 0), 1);
  return SOFT + (1 - SOFT) * hw;
}

static void split(float level, float *hw, float *factor) {
  *hw = level >= SOFT ? (level - SOFT) / (1 - SOFT) : 0;
  *factor = level >= SOFT ? 1 : DIMMEST + (1 - DIMMEST) * level / SOFT;
}

static void dim(Screen *s, float factor) {
  if (factor < 1 && !s->gamma) {
    s->gamma = calloc(3 * GAMMA, sizeof(float));
    if (!s->gamma || CGGetDisplayTransferByTable(s->id, GAMMA, s->gamma, s->gamma + GAMMA, s->gamma + 2 * GAMMA, &s->gamma_size) ||
        !s->gamma_size) {
      free(s->gamma);
      s->gamma = NULL;
      return;
    }
  }
  if (!s->gamma) return;
  float table[3 * GAMMA];
  for (int i = 0; i < 3 * GAMMA; i++) table[i] = s->gamma[i] * factor;
  // macOS puts the display's own table back if Ledge quits.
  CGSetDisplayTransferByTable(s->id, s->gamma_size, table, table + GAMMA, table + 2 * GAMMA);
  s->factor = factor;
  if (factor >= 1) {
    free(s->gamma);
    s->gamma = NULL;
  }
}

static bool load_api(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const char *iokit = "/System/Library/Frameworks/IOKit.framework/IOKit";
    av_create = system_symbol(iokit, "IOAVServiceCreateWithService");
    av_read = system_symbol(iokit, "IOAVServiceReadI2C");
    av_write = system_symbol(iokit, "IOAVServiceWriteI2C");
  });
  return av_create && av_read && av_write;
}

// False when the monitor can't be driven (no DDC/CI answer): the caller presses the key.
bool ddc_step(CGDirectDisplayID display, int steps, bool fine, float *level) {
  if (!load_api()) return false;
  refresh();
  Screen *s = NULL;
  for (int i = 0; i < gScreenCount; i++)
    if (gScreens[i].id == display) s = &gScreens[i];
  double t = now();
  if (!s || s->monitor < 0 || t < s->deaf_until) return false;
  IOAVServiceRef service = gMonitors[s->monitor].service;
  if (!s->read || t - s->read_at > STALE) {
    uint16_t value, max;
    if (vcp_read(service, BRIGHTNESS, &value, &max)) {
      s->now = value;
      s->max = max;
      s->read = true;
    } else if (!s->read) {
      s->deaf_until = now() + DEAF;
      return false;
    }  // a slow answer mid-session: go on from where we were
  }
  *level = level_after(joined((float)s->now / (float)s->max, s->factor), steps, fine);
  float hw, factor;
  split(*level, &hw, &factor);
  if (factor < 1 || s->gamma) dim(s, factor);
  s->now = (uint16_t)roundf(hw * (float)s->max);
  s->read_at = now();
  send_level(service, s->now);
  return true;
}

#else

// IOAVService exists on Apple silicon only; on Intel the key goes to the monitor app.
bool ddc_step(CGDirectDisplayID display, int steps, bool fine, float *level) {
  (void)display, (void)steps, (void)fine, (void)level;
  return false;
}

#endif
