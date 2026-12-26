#ifndef RUNNER_PEREKID_NATIVE_H_
#define RUNNER_PEREKID_NATIVE_H_

#include <windows.h>
#include <flutter/flutter_engine.h>

namespace perekid {
void Register(flutter::FlutterEngine* engine, HWND window, HWND view);
}

#endif
