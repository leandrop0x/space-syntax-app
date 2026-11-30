#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <cstdint>
#include <cwchar>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  int needed = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) {
    return std::wstring();
  }
  std::wstring out(static_cast<size_t>(needed), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        out.data(), needed);
  return out;
}

flutter::EncodableMap ReadDeviceBudget() {
  MEMORYSTATUSEX mem{};
  mem.dwLength = sizeof(mem);
  int64_t avail_bytes = 0;
  int64_t phys_bytes = 0;
  if (::GlobalMemoryStatusEx(&mem) != 0) {
    avail_bytes = static_cast<int64_t>(mem.ullAvailPhys);
    phys_bytes = static_cast<int64_t>(mem.ullTotalPhys);
  }

  SYSTEM_INFO sys{};
  ::GetSystemInfo(&sys);
  int64_t processors =
      sys.dwNumberOfProcessors > 0
          ? static_cast<int64_t>(sys.dwNumberOfProcessors)
          : 4;

  SYSTEM_POWER_STATUS pwr{};
  bool low_power =
      (::GetSystemPowerStatus(&pwr) != 0) && (pwr.SystemStatusFlag == 1);

  int64_t disk_free = 0;
  wchar_t dir_buf[MAX_PATH] = {0};
  DWORD len = ::GetEnvironmentVariableW(L"LOCALAPPDATA", dir_buf, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) {
    if (::GetModuleFileNameW(nullptr, dir_buf, MAX_PATH) > 0) {
      wchar_t* sep = std::wcsrchr(dir_buf, L'\\');
      if (sep != nullptr) {
        *(sep + 1) = L'\0';
      }
    }
  }
  if (dir_buf[0] != L'\0') {
    ULARGE_INTEGER free_caller{};
    ULARGE_INTEGER total_bytes{};
    ULARGE_INTEGER total_free{};
    if (::GetDiskFreeSpaceExW(dir_buf, &free_caller, &total_bytes,
                              &total_free) != 0) {
      disk_free = static_cast<int64_t>(free_caller.QuadPart);
    }
  }

  return flutter::EncodableMap{
      {flutter::EncodableValue("available_bytes"),
       flutter::EncodableValue(avail_bytes)},
      {flutter::EncodableValue("physical_bytes"),
       flutter::EncodableValue(phys_bytes)},
      {flutter::EncodableValue("processors"),
       flutter::EncodableValue(processors)},
      {flutter::EncodableValue("low_power"),
       flutter::EncodableValue(low_power)},
      {flutter::EncodableValue("disk_free_bytes"),
       flutter::EncodableValue(disk_free)},
  };
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterNativeChannels();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() { this->Show(); });
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::RegisterNativeChannels() {
  auto* messenger = flutter_controller_->engine()->messenger();
  const auto& codec = flutter::StandardMethodCodec::GetInstance();

  device_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "dev.leandrop0x.foreground/device", &codec);
  device_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() == "budget") {
          result->Success(flutter::EncodableValue(ReadDeviceBudget()));
        } else {
          result->NotImplemented();
        }
      });

  HWND hwnd = GetHandle();
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "dev.leandrop0x.foreground/window", &codec);
  window_channel_->SetMethodCallHandler(
      [hwnd](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "setTitle") {
          const auto* title = std::get_if<std::string>(call.arguments());
          if (title != nullptr && hwnd != nullptr) {
            std::wstring full = L"SpaceSyntaxApp";
            if (!title->empty()) {
              full = Utf16FromUtf8(*title) + L" \u2014 SpaceSyntaxApp";
            }
            ::SetWindowTextW(hwnd, full.c_str());
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::OnDestroy() {
  device_channel_.reset();
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
