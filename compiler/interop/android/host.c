/* Android NativeActivity host for the LuaNC AOT prototype.
 *
 * Creates the LuaNC runtime, roots a C `print` that reports through
 * logcat, runs the AOT-compiled Lua program with lnc_aot_run (no Lua
 * interpreter, no bytecode) and finishes the activity. */
#include <android/log.h>
#include <android_native_app_glue.h>
#include <android/native_activity.h>
#include <stdio.h>
#include <string.h>
#include "luanc_rt.h"

extern int lnc_aot_run(lnc_state *S);

#define TAG "LuaNCAndroid"

static int android_print(lnc_state *S, lnc_value *args, int nargs,
                         lnc_value *out, int outcap) {
  char buf[1024];
  size_t len = 0;
  int i;
  (void)out; (void)outcap;
  buf[0] = '\0';
  for (i = 0; i < nargs && len + 8 < sizeof(buf); i++) {
    lnc_value s = lnc_tostring(S, args[i]);
    const char *p = s.tag == LNC_TSTR ? lnc_strdata(s) : "?";
    size_t n = s.tag == LNC_TSTR ? lnc_strlen(s) : 1;
    if (i > 0) buf[len++] = ' ';
    if (n > sizeof(buf) - len - 1) n = sizeof(buf) - len - 1;
    memcpy(buf + len, p, n);
    len += n;
  }
  buf[len] = '\0';
  __android_log_print(ANDROID_LOG_INFO, TAG, "%s", buf);
  return 0;
}

static int ran = 0;

static void run_luanc(void) {
  lnc_state *S;
  int code;
  __android_log_print(ANDROID_LOG_INFO, TAG, "NativeActivity starting");
  S = lnc_newstate();
  if (!S) {
    __android_log_print(ANDROID_LOG_ERROR, TAG, "lnc_newstate failed");
    return;
  }
  lnc_openlibs(S);
  lnc_setglobal(S, "print", lnc_newcclosure(S, android_print, 0));
  code = lnc_aot_run(S);
  __android_log_print(ANDROID_LOG_INFO, TAG, "LuaNC Android AOT exit=%d", code);
  lnc_closestate(S);
}

static void handle_cmd(struct android_app *app, int32_t cmd) {
  if (cmd == APP_CMD_INIT_WINDOW && !ran) {
    ran = 1;
    run_luanc();
    ANativeActivity_finish(app->activity);
  }
}

void android_main(struct android_app *app) {
  app->onAppCmd = handle_cmd;
  while (!app->destroyRequested) {
    int events;
    struct android_poll_source *source;
    while (ALooper_pollOnce(-1, NULL, &events, (void **)&source) >= 0) {
      if (source) source->process(app, source);
      if (app->destroyRequested) break;
    }
  }
}
