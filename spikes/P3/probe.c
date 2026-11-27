// P3 probe: DisplayServices brightness (built-in only), login.framework dlsym (NO invoke), AX trust check.
// Safety: never calls SACLockScreenImmediate. Never touches non-built-in displays.
#include <stdio.h>
#include <stdlib.h>
#include <dlfcn.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <ApplicationServices/ApplicationServices.h>

typedef int (*GetB)(CGDirectDisplayID, float *);
typedef int (*SetB)(CGDirectDisplayID, float);
typedef bool (*CanChange)(CGDirectDisplayID);

static volatile float g_orig = -1; static CGDirectDisplayID g_id = 0; static SetB g_set = NULL;
static void restore(int s) { if (g_set && g_orig >= 0) g_set(g_id, g_orig); _exit(130); }

static double now_ms(void){ struct timespec t; clock_gettime(CLOCK_MONOTONIC,&t); return t.tv_sec*1000.0+t.tv_nsec/1e6; }

int main(void) {
  // --- displays
  CGDirectDisplayID ids[16]; uint32_t n = 0;
  CGGetOnlineDisplayList(16, ids, &n);
  printf("online_displays=%u\n", n);
  CGDirectDisplayID builtin = 0; int have_builtin = 0;
  for (uint32_t i = 0; i < n; i++) {
    int b = CGDisplayIsBuiltin(ids[i]);
    printf("display id=%u builtin=%d main=%d %ux%u\n", ids[i], b, CGDisplayIsMain(ids[i]), (unsigned)CGDisplayPixelsWide(ids[i]), (unsigned)CGDisplayPixelsHigh(ids[i]));
    if (b && !have_builtin) { builtin = ids[i]; have_builtin = 1; }
  }
  printf("builtin_present=%d\n", have_builtin);

  // --- DisplayServices
  const char *dsPath = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices";
  void *ds = dlopen(dsPath, RTLD_NOW);
  printf("dlopen DisplayServices: %s%s\n", ds ? "OK" : "FAIL ", ds ? "" : dlerror());
  GetB get = ds ? (GetB)dlsym(ds, "DisplayServicesGetBrightness") : NULL;
  SetB set = ds ? (SetB)dlsym(ds, "DisplayServicesSetBrightness") : NULL;
  CanChange can = ds ? (CanChange)dlsym(ds, "DisplayServicesCanChangeBrightness") : NULL;
  printf("dlsym GetBrightness=%s SetBrightness=%s CanChangeBrightness=%s\n", get?"OK":"NULL", set?"OK":"NULL", can?"OK":"NULL");
  if (have_builtin && can) printf("CanChangeBrightness(builtin)=%d\n", can(builtin));

  if (have_builtin && get) {
    float v = -1; double t0 = now_ms(); int rc = get(builtin, &v); double t1 = now_ms();
    printf("GetBrightness rc=%d value=%.9f (%.3f ms)\n", rc, v, t1 - t0);
    // latency of repeated reads
    double sum=0; for(int i=0;i<20;i++){ float x; double a=now_ms(); get(builtin,&x); sum+=now_ms()-a; }
    printf("GetBrightness avg_ms_over_20=%.3f\n", sum/20);
    if (rc == 0 && v >= 0 && set) {
      g_orig = v; g_id = builtin; g_set = set;
      signal(SIGINT, restore); signal(SIGTERM, restore); signal(SIGHUP, restore);
      float target = (v <= 0.95f) ? v + 0.05f : v - 0.05f;
      double s0 = now_ms(); int src = set(builtin, target); double s1 = now_ms();
      float rb = -1; usleep(200000); get(builtin, &rb);
      printf("SetBrightness(%.9f) rc=%d (%.3f ms) readback_after_200ms=%.9f\n", target, src, s1 - s0, rb);
      usleep(800000);
      double r0 = now_ms(); int rrc = set(builtin, g_orig); double r1 = now_ms();
      usleep(300000);
      float fin = -1; get(builtin, &fin);
      printf("Restore SetBrightness(%.9f) rc=%d (%.3f ms) final_readback=%.9f exact_match=%d\n", g_orig, rrc, r1 - r0, fin, fin == g_orig);
      if (fin != g_orig) { // one retry
        set(builtin, g_orig); usleep(300000); get(builtin, &fin);
        printf("Restore retry final_readback=%.9f exact_match=%d\n", fin, fin == g_orig);
      }
      g_set = NULL;
    }
  } else {
    printf("SKIP brightness get/set: builtin=%d get=%p\n", have_builtin, (void*)get);
  }

  // --- login.framework (resolve only; NEVER invoke)
  const char *lp = "/System/Library/PrivateFrameworks/login.framework/login";
  void *lg = dlopen(lp, RTLD_NOW);
  printf("dlopen login.framework: %s%s\n", lg ? "OK" : "FAIL ", lg ? "" : dlerror());
  void *sym = lg ? dlsym(lg, "SACLockScreenImmediate") : NULL;
  printf("dlsym SACLockScreenImmediate=%s (%p) -- NOT INVOKED (by design)\n", sym?"OK":"NULL", sym);

  // --- Accessibility trust (no prompt)
  printf("AXIsProcessTrusted=%d (this probe binary / parent responsible process)\n", AXIsProcessTrusted());
  return 0;
}
