/* Diagnostic probe: the smallest WGL context, printing every step.
 *
 * It separates "Mesa cannot initialize on this machine" from "the engine uses
 * Mesa wrongly": the probe links opengl32 like LOVE does, and a hang or an
 * error names the exact step.  It is compiled and run by
 * ci_love_native_windows.sh; it is never part of a distribution.
 */
#include <windows.h>
#include <GL/gl.h>
#include <stdio.h>

static void step(const char *name) { printf("GLPROBE %s\n", name); fflush(stdout); }

int main(void) {
  WNDCLASSA wc;
  HWND hwnd;
  HDC dc;
  PIXELFORMATDESCRIPTOR pfd;
  int fmt;
  HGLRC rc;

  memset(&wc, 0, sizeof wc);
  wc.lpfnWndProc = DefWindowProcA;
  wc.hInstance = GetModuleHandle(NULL);
  wc.lpszClassName = "glprobe";
  step("main");
  if (!RegisterClassA(&wc)) { printf("RegisterClass failed: %lu\n", GetLastError()); return 1; }
  hwnd = CreateWindowA("glprobe", "glprobe", WS_OVERLAPPEDWINDOW, 0, 0, 64, 64,
                       NULL, NULL, wc.hInstance, NULL);
  step("window");
  if (!hwnd) { printf("CreateWindow failed: %lu\n", GetLastError()); return 1; }
  dc = GetDC(hwnd);
  step("dc");
  memset(&pfd, 0, sizeof pfd);
  pfd.nSize = sizeof pfd;
  pfd.nVersion = 1;
  pfd.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
  pfd.iPixelType = PFD_TYPE_RGBA;
  pfd.cColorBits = 32;
  pfd.cDepthBits = 24;
  fmt = ChoosePixelFormat(dc, &pfd);
  step("choose-pixel-format");
  if (!fmt) { printf("ChoosePixelFormat failed: %lu\n", GetLastError()); return 1; }
  if (!SetPixelFormat(dc, fmt, &pfd)) { printf("SetPixelFormat failed: %lu\n", GetLastError()); return 1; }
  step("set-pixel-format");
  rc = wglCreateContext(dc);
  step("create-context");
  if (!rc) { printf("wglCreateContext failed: %lu\n", GetLastError()); return 1; }
  if (!wglMakeCurrent(dc, rc)) { printf("wglMakeCurrent failed: %lu\n", GetLastError()); return 1; }
  step("make-current");
  printf("GL_VERSION=%s\n", (const char *)glGetString(GL_VERSION));
  printf("GL_RENDERER=%s\n", (const char *)glGetString(GL_RENDERER));
  fflush(stdout);
  return 0;
}
