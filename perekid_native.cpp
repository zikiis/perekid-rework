#pragma warning(disable : 4100 4244 4267)
#include "perekid_native.h"

#include <windows.h>
#include <objbase.h>
#include <oleidl.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <shlobj.h>
#include <shobjidl.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>
#include <vector>

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "shlwapi.lib")

namespace perekid {
namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr UINT kTrayMessage = WM_APP + 41;
constexpr UINT kTrayId = 1;

std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_channel;
HWND g_window = nullptr;
HWND g_view = nullptr;
bool g_tray = false;
WNDPROC g_previous = nullptr;

std::string Utf8(const wchar_t* wide) {
  if (!wide || !*wide) return std::string();
  int size = ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0, nullptr, nullptr);
  std::string out(size, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, &out[0], size, nullptr, nullptr);
  out.resize(size - 1);
  return out;
}

std::wstring Wide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int size = ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  std::wstring out(size, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, &out[0], size);
  out.resize(size - 1);
  return out;
}

std::wstring Argument(const EncodableValue* args, const char* key) {
  if (!args) return std::wstring();
  const auto* map = std::get_if<EncodableMap>(args);
  if (!map) return std::wstring();
  auto it = map->find(EncodableValue(key));
  if (it == map->end()) return std::wstring();
  const auto* text = std::get_if<std::string>(&it->second);
  return text ? Wide(*text) : std::wstring();
}

std::string KnownFolder(REFKNOWNFOLDERID id) {
  PWSTR path = nullptr;
  std::string result;
  if (SUCCEEDED(::SHGetKnownFolderPath(id, KF_FLAG_CREATE, nullptr, &path))) {
    result = Utf8(path);
  }
  ::CoTaskMemFree(path);
  return result;
}

std::string ItemPath(IShellItem* item) {
  PWSTR path = nullptr;
  std::string result;
  if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
    result = Utf8(path);
    ::CoTaskMemFree(path);
  }
  return result;
}

std::vector<std::string> Pick(bool folder) {
  std::vector<std::string> paths;
  IFileOpenDialog* dialog = nullptr;
  if (FAILED(::CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&dialog)))) {
    return paths;
  }
  DWORD options = 0;
  dialog->GetOptions(&options);
  dialog->SetOptions(options | FOS_FORCEFILESYSTEM |
                     (folder ? FOS_PICKFOLDERS : FOS_ALLOWMULTISELECT));
  if (SUCCEEDED(dialog->Show(g_window))) {
    IShellItemArray* items = nullptr;
    if (SUCCEEDED(dialog->GetResults(&items))) {
      DWORD count = 0;
      items->GetCount(&count);
      for (DWORD i = 0; i < count; ++i) {
        IShellItem* item = nullptr;
        if (SUCCEEDED(items->GetItemAt(i, &item))) {
          std::string path = ItemPath(item);
          if (!path.empty()) paths.push_back(path);
          item->Release();
        }
      }
      items->Release();
    }
  }
  dialog->Release();
  return paths;
}

void Notify(const std::wstring& title, const std::wstring& body) {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = g_window;
  data.uID = kTrayId;
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_INFO;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = reinterpret_cast<HICON>(::GetClassLongPtrW(g_window, GCLP_HICON));
  if (!data.hIcon) data.hIcon = ::LoadIconW(nullptr, IDI_APPLICATION);
  wcsncpy_s(data.szTip, L"Perekid", _TRUNCATE);
  wcsncpy_s(data.szInfoTitle, title.c_str(), _TRUNCATE);
  wcsncpy_s(data.szInfo, body.c_str(), _TRUNCATE);
  data.dwInfoFlags = NIIF_INFO;
  ::Shell_NotifyIconW(g_tray ? NIM_MODIFY : NIM_ADD, &data);
  g_tray = true;
  if (::GetForegroundWindow() != g_window) {
    FLASHWINFO flash = {sizeof(flash), g_window, FLASHW_TRAY | FLASHW_TIMERNOFG, 0, 0};
    ::FlashWindowEx(&flash);
  }
}

void SendDrag(bool active) {
  g_channel->InvokeMethod("onDrag", std::make_unique<EncodableValue>(active));
}

// Accepts files dragged from Explorer.
class DropTarget : public IDropTarget {
 public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** object) override {
    if (iid == IID_IUnknown || iid == IID_IDropTarget) {
      *object = static_cast<IDropTarget*>(this);
      return S_OK;
    }
    *object = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return 1; }
  ULONG STDMETHODCALLTYPE Release() override { return 1; }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD, POINTL, DWORD* effect) override {
    FORMATETC format = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    accepts_ = data->QueryGetData(&format) == S_OK;
    *effect = accepts_ ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    if (accepts_) SendDrag(true);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL, DWORD* effect) override {
    *effect = accepts_ ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DragLeave() override {
    SendDrag(false);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD, POINTL, DWORD* effect) override {
    *effect = DROPEFFECT_NONE;
    FORMATETC format = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM medium = {};
    if (FAILED(data->GetData(&format, &medium))) {
      SendDrag(false);
      return S_OK;
    }
    HDROP drop = static_cast<HDROP>(medium.hGlobal);
    EncodableList paths;
    UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
    for (UINT i = 0; i < count; ++i) {
      UINT length = ::DragQueryFileW(drop, i, nullptr, 0);
      std::wstring path(length + 1, L'\0');
      ::DragQueryFileW(drop, i, &path[0], length + 1);
      paths.push_back(EncodableValue(Utf8(path.c_str())));
    }
    ::ReleaseStgMedium(&medium);
    *effect = DROPEFFECT_COPY;
    g_channel->InvokeMethod("onDrop", std::make_unique<EncodableValue>(paths));
    return S_OK;
  }

 private:
  bool accepts_ = false;
};

DropTarget g_drop;

LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == kTrayMessage) {
    if (LOWORD(lparam) == WM_LBUTTONUP || LOWORD(lparam) == NIN_BALLOONUSERCLICK) {
      ::ShowWindow(hwnd, SW_RESTORE);
      ::SetForegroundWindow(hwnd);
    }
    return 0;
  }
  if (message == WM_GETMINMAXINFO) {
    auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
    double scale = ::GetDpiForWindow(hwnd) / 96.0;
    info->ptMinTrackSize.x = static_cast<LONG>(900 * scale);
    info->ptMinTrackSize.y = static_cast<LONG>(620 * scale);
    return 0;
  }
  if (message == WM_DESTROY) {
    if (g_tray) {
      NOTIFYICONDATAW data = {};
      data.cbSize = sizeof(data);
      data.hWnd = hwnd;
      data.uID = kTrayId;
      ::Shell_NotifyIconW(NIM_DELETE, &data);
      g_tray = false;
    }
    ::RevokeDragDrop(g_view);
  }
  return ::CallWindowProcW(g_previous, hwnd, message, wparam, lparam);
}

}  // namespace

void Register(flutter::FlutterEngine* engine, HWND window, HWND view) {
  g_window = window;
  g_view = view;
  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      engine->messenger(), "perekid/native",
      &flutter::StandardMethodCodec::GetInstance());

  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        const std::string& method = call.method_name();
        if (method == "deviceInfo") {
          EncodableMap info;
          info[EncodableValue("dataDir")] =
              EncodableValue(KnownFolder(FOLDERID_RoamingAppData) + "\\Perekid");
          info[EncodableValue("downloads")] = EncodableValue(KnownFolder(FOLDERID_Downloads));
          result->Success(EncodableValue(info));
        } else if (method == "pickFiles") {
          EncodableList list;
          for (const auto& path : Pick(false)) list.push_back(EncodableValue(path));
          result->Success(EncodableValue(list));
        } else if (method == "pickFolder") {
          auto paths = Pick(true);
          result->Success(paths.empty() ? EncodableValue() : EncodableValue(paths[0]));
        } else if (method == "open") {
          std::wstring path = Argument(call.arguments(), "location");
          // Received programs and scripts are revealed, never executed.
          const wchar_t* extension = ::PathFindExtensionW(path.c_str());
          for (const wchar_t* risky : {L".exe", L".msi", L".bat", L".cmd", L".com", L".scr",
                                       L".ps1", L".vbs", L".js", L".jar", L".lnk", L".hta"}) {
            if (::_wcsicmp(extension, risky) == 0) {
              PIDLIST_ABSOLUTE item = ::ILCreateFromPathW(path.c_str());
              if (item) {
                ::SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
                ::ILFree(item);
              }
              result->Success(EncodableValue(true));
              return;
            }
          }
          HINSTANCE code = ::ShellExecuteW(g_window, nullptr, path.c_str(), nullptr, nullptr,
                                           SW_SHOWNORMAL);
          result->Success(EncodableValue(reinterpret_cast<INT_PTR>(code) > 32));
        } else if (method == "reveal") {
          std::wstring path = Argument(call.arguments(), "location");
          PIDLIST_ABSOLUTE item = ::ILCreateFromPathW(path.c_str());
          if (item) {
            ::SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
            ::ILFree(item);
          }
          result->Success();
        } else if (method == "notify") {
          Notify(Argument(call.arguments(), "title"), Argument(call.arguments(), "body"));
          result->Success();
        } else if (method == "setBusy") {
          const auto* map = std::get_if<EncodableMap>(call.arguments());
          bool busy = false;
          if (map) {
            auto it = map->find(EncodableValue("busy"));
            if (it != map->end()) busy = std::get<bool>(it->second);
          }
          // Keep the PC awake while transferring.
          ::SetThreadExecutionState(busy ? ES_CONTINUOUS | ES_SYSTEM_REQUIRED : ES_CONTINUOUS);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  g_previous = reinterpret_cast<WNDPROC>(
      ::SetWindowLongPtrW(window, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(WindowProc)));
  if (SUCCEEDED(::OleInitialize(nullptr))) {
    ::RegisterDragDrop(view, &g_drop);
  }
}

}  // namespace perekid
