/* Opt-in, link-time Raylib bridge. This deliberately exposes a small typed
 * window API; it is not a Lua C module loader or general FFI. */
#include "luanc_rt.h"
#include <raylib.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

static int raylib_window_open;
static int raylib_drawing;

static int raylib_int(lnc_state *S, lnc_value *args, int nargs, int i,
                      int min, int max, const char *name) {
  if (i > nargs || args[i - 1].tag != LNC_TINT ||
      args[i - 1].u.i < min || args[i - 1].u.i > max)
    lnc_runtime_error(S, "raylib.%s: argument #%d must be an integer in [%d, %d]",
                      name, i, min, max);
  return (int)args[i - 1].u.i;
}

static char *raylib_text(lnc_state *S, lnc_value *args, int nargs, int i,
                         const char *name) {
  size_t n;
  char *text;
  if (i > nargs || args[i - 1].tag != LNC_TSTR)
    lnc_runtime_error(S, "raylib.%s: argument #%d must be a string", name, i);
  n = lnc_strlen(args[i - 1]);
  if (n > (size_t)INT_MAX || memchr(lnc_strdata(args[i - 1]), '\0', n))
    lnc_runtime_error(S, "raylib.%s: text must be NUL-free and fit in int", name);
  text = (char *)malloc(n + 1);
  if (!text) lnc_runtime_error(S, "raylib.%s: cannot allocate text buffer", name);
  memcpy(text, lnc_strdata(args[i - 1]), n);
  text[n] = '\0';
  return text;
}

static int raylib_open_window(lnc_state *S, lnc_value *a, int n,
                              lnc_value *out, int cap) {
  int width = raylib_int(S, a, n, 1, 1, 16384, "open_window");
  int height = raylib_int(S, a, n, 2, 1, 16384, "open_window");
  char *title = raylib_text(S, a, n, 3, "open_window");
  if (raylib_window_open) {
    free(title);
    lnc_runtime_error(S, "raylib.open_window: a window is already open");
  }
  InitWindow(width, height, title);
  free(title);
  if (!IsWindowReady()) lnc_runtime_error(S, "raylib.open_window: Raylib could not open a window");
  raylib_window_open = 1;
  return cap > 0 ? (out[0] = lnc_boolv(1), 1) : 0;
}

static int raylib_window_ready(lnc_state *S, lnc_value *a, int n,
                               lnc_value *out, int cap) {
  (void)a; (void)n;
  if (!raylib_window_open) lnc_runtime_error(S, "raylib: no window is open");
  return cap > 0 ? (out[0] = lnc_boolv(IsWindowReady()), 1) : 0;
}

static int raylib_should_close(lnc_state *S, lnc_value *a, int n,
                               lnc_value *out, int cap) {
  (void)a; (void)n;
  if (!raylib_window_open) lnc_runtime_error(S, "raylib: no window is open");
  return cap > 0 ? (out[0] = lnc_boolv(WindowShouldClose()), 1) : 0;
}

static int raylib_set_target_fps(lnc_state *S, lnc_value *a, int n,
                                lnc_value *out, int cap) {
  int fps = raylib_int(S, a, n, 1, 1, 240, "set_target_fps");
  (void)out; (void)cap;
  if (!raylib_window_open) lnc_runtime_error(S, "raylib.set_target_fps: no window is open");
  SetTargetFPS(fps);
  return 0;
}

static int raylib_begin(lnc_state *S, lnc_value *a, int n,
                        lnc_value *out, int cap) {
  (void)a; (void)n; (void)out; (void)cap;
  if (!raylib_window_open || raylib_drawing)
    lnc_runtime_error(S, "raylib.begin_drawing: invalid window/drawing state");
  BeginDrawing();
  raylib_drawing = 1;
  return 0;
}

static int raylib_clear(lnc_state *S, lnc_value *a, int n,
                        lnc_value *out, int cap) {
  Color color;
  (void)out; (void)cap;
  if (!raylib_window_open || !raylib_drawing)
    lnc_runtime_error(S, "raylib.clear_background: call between begin_drawing and end_drawing");
  color.r = (unsigned char)raylib_int(S, a, n, 1, 0, 255, "clear_background");
  color.g = (unsigned char)raylib_int(S, a, n, 2, 0, 255, "clear_background");
  color.b = (unsigned char)raylib_int(S, a, n, 3, 0, 255, "clear_background");
  color.a = (unsigned char)raylib_int(S, a, n, 4, 0, 255, "clear_background");
  ClearBackground(color);
  return 0;
}

static int raylib_draw_text(lnc_state *S, lnc_value *a, int n,
                            lnc_value *out, int cap) {
  char *text;
  int x, y, size;
  Color color;
  (void)out; (void)cap;
  if (!raylib_window_open || !raylib_drawing)
    lnc_runtime_error(S, "raylib.draw_text: call between begin_drawing and end_drawing");
  x = raylib_int(S, a, n, 2, -16384, 16384, "draw_text");
  y = raylib_int(S, a, n, 3, -16384, 16384, "draw_text");
  size = raylib_int(S, a, n, 4, 1, 4096, "draw_text");
  color.r = (unsigned char)raylib_int(S, a, n, 5, 0, 255, "draw_text");
  color.g = (unsigned char)raylib_int(S, a, n, 6, 0, 255, "draw_text");
  color.b = (unsigned char)raylib_int(S, a, n, 7, 0, 255, "draw_text");
  color.a = (unsigned char)raylib_int(S, a, n, 8, 0, 255, "draw_text");
  text = raylib_text(S, a, n, 1, "draw_text");
  DrawText(text, x, y, size, color);
  free(text);
  return 0;
}

static int raylib_draw_rectangle(lnc_state *S, lnc_value *a, int n,
                                 lnc_value *out, int cap) {
  int x, y, width, height;
  Color color;
  (void)out; (void)cap;
  if (!raylib_window_open || !raylib_drawing)
    lnc_runtime_error(S, "raylib.draw_rectangle: call between begin_drawing and end_drawing");
  x = raylib_int(S, a, n, 1, -16384, 16384, "draw_rectangle");
  y = raylib_int(S, a, n, 2, -16384, 16384, "draw_rectangle");
  width = raylib_int(S, a, n, 3, 1, 16384, "draw_rectangle");
  height = raylib_int(S, a, n, 4, 1, 16384, "draw_rectangle");
  color.r = (unsigned char)raylib_int(S, a, n, 5, 0, 255, "draw_rectangle");
  color.g = (unsigned char)raylib_int(S, a, n, 6, 0, 255, "draw_rectangle");
  color.b = (unsigned char)raylib_int(S, a, n, 7, 0, 255, "draw_rectangle");
  color.a = (unsigned char)raylib_int(S, a, n, 8, 0, 255, "draw_rectangle");
  DrawRectangle(x, y, width, height, color);
  return 0;
}

static int raylib_draw_circle(lnc_state *S, lnc_value *a, int n,
                              lnc_value *out, int cap) {
  int x, y, radius;
  Color color;
  (void)out; (void)cap;
  if (!raylib_window_open || !raylib_drawing)
    lnc_runtime_error(S, "raylib.draw_circle: call between begin_drawing and end_drawing");
  x = raylib_int(S, a, n, 1, -16384, 16384, "draw_circle");
  y = raylib_int(S, a, n, 2, -16384, 16384, "draw_circle");
  radius = raylib_int(S, a, n, 3, 1, 16384, "draw_circle");
  color.r = (unsigned char)raylib_int(S, a, n, 4, 0, 255, "draw_circle");
  color.g = (unsigned char)raylib_int(S, a, n, 5, 0, 255, "draw_circle");
  color.b = (unsigned char)raylib_int(S, a, n, 6, 0, 255, "draw_circle");
  color.a = (unsigned char)raylib_int(S, a, n, 7, 0, 255, "draw_circle");
  DrawCircle(x, y, (float)radius, color);
  return 0;
}

static int raylib_draw_line(lnc_state *S, lnc_value *a, int n,
                            lnc_value *out, int cap) {
  int x1, y1, x2, y2;
  Color color;
  (void)out; (void)cap;
  if (!raylib_window_open || !raylib_drawing)
    lnc_runtime_error(S, "raylib.draw_line: call between begin_drawing and end_drawing");
  x1 = raylib_int(S, a, n, 1, -16384, 16384, "draw_line");
  y1 = raylib_int(S, a, n, 2, -16384, 16384, "draw_line");
  x2 = raylib_int(S, a, n, 3, -16384, 16384, "draw_line");
  y2 = raylib_int(S, a, n, 4, -16384, 16384, "draw_line");
  color.r = (unsigned char)raylib_int(S, a, n, 5, 0, 255, "draw_line");
  color.g = (unsigned char)raylib_int(S, a, n, 6, 0, 255, "draw_line");
  color.b = (unsigned char)raylib_int(S, a, n, 7, 0, 255, "draw_line");
  color.a = (unsigned char)raylib_int(S, a, n, 8, 0, 255, "draw_line");
  DrawLine(x1, y1, x2, y2, color);
  return 0;
}

static int raylib_key_pressed(lnc_state *S, lnc_value *a, int n,
                              lnc_value *out, int cap) {
  int key = raylib_int(S, a, n, 1, 0, 512, "key_pressed");
  if (!raylib_window_open) lnc_runtime_error(S, "raylib.key_pressed: no window is open");
  return cap > 0 ? (out[0] = lnc_boolv(IsKeyPressed(key)), 1) : 0;
}

static int raylib_key_down(lnc_state *S, lnc_value *a, int n,
                           lnc_value *out, int cap) {
  int key = raylib_int(S, a, n, 1, 0, 512, "key_down");
  if (!raylib_window_open) lnc_runtime_error(S, "raylib.key_down: no window is open");
  return cap > 0 ? (out[0] = lnc_boolv(IsKeyDown(key)), 1) : 0;
}

static int raylib_end(lnc_state *S, lnc_value *a, int n,
                      lnc_value *out, int cap) {
  (void)a; (void)n; (void)out; (void)cap;
  if (!raylib_window_open || !raylib_drawing)
    lnc_runtime_error(S, "raylib.end_drawing: drawing was not started");
  EndDrawing();
  raylib_drawing = 0;
  return 0;
}

static int raylib_close(lnc_state *S, lnc_value *a, int n,
                        lnc_value *out, int cap) {
  (void)a; (void)n; (void)out; (void)cap;
  if (raylib_drawing) lnc_runtime_error(S, "raylib.close_window: end drawing first");
  if (raylib_window_open) {
    CloseWindow();
    raylib_window_open = 0;
  }
  return 0;
}

void lnc_openraylib(lnc_state *S) {
  lnc_table *lib = lnc_newlib(S, "raylib");
  lnc_setfunc(S, lib, "open_window", raylib_open_window);
  lnc_setfunc(S, lib, "is_window_ready", raylib_window_ready);
  lnc_setfunc(S, lib, "window_should_close", raylib_should_close);
  lnc_setfunc(S, lib, "set_target_fps", raylib_set_target_fps);
  lnc_setfunc(S, lib, "begin_drawing", raylib_begin);
  lnc_setfunc(S, lib, "clear_background", raylib_clear);
  lnc_setfunc(S, lib, "draw_text", raylib_draw_text);
  lnc_setfunc(S, lib, "draw_rectangle", raylib_draw_rectangle);
  lnc_setfunc(S, lib, "draw_circle", raylib_draw_circle);
  lnc_setfunc(S, lib, "draw_line", raylib_draw_line);
  lnc_setfunc(S, lib, "key_pressed", raylib_key_pressed);
  lnc_setfunc(S, lib, "key_down", raylib_key_down);
  lnc_setfunc(S, lib, "end_drawing", raylib_end);
  lnc_setfunc(S, lib, "close_window", raylib_close);
  lnc_setfield(S, lnc_tablev(lib), lnc_newstr_c(S, "KEY_SPACE"), lnc_intv(KEY_SPACE));
  lnc_setfield(S, lnc_tablev(lib), lnc_newstr_c(S, "KEY_ESCAPE"), lnc_intv(KEY_ESCAPE));
}
