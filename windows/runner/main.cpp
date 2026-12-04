#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Enforce single-instance on Windows: if already running, bring existing window to front.
  HANDLE single_instance_mutex =
      ::CreateMutexW(nullptr, TRUE, L"Local\\WebRTCGatewayGUI_SingleInstance");
  if (single_instance_mutex != nullptr &&
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing_hwnd =
        ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"WebRTC Gateway");
    if (existing_hwnd != nullptr) {
      ::ShowWindow(existing_hwnd, SW_SHOW);
      ::ShowWindow(existing_hwnd, SW_RESTORE);
      ::SetForegroundWindow(existing_hwnd);
    }
    ::CloseHandle(single_instance_mutex);
    return EXIT_SUCCESS;
  }

  // Bind this process and all spawned child processes (agent.exe / signal.exe)
  // to a Win32 Job Object with KILL_ON_JOB_CLOSE so force-kill or native crash
  // never leaves orphaned core processes running in the background.
  HANDLE child_job = ::CreateJobObjectW(nullptr, nullptr);
  if (child_job != nullptr) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION job_info = {};
    job_info.BasicLimitInformation.LimitFlags =
        JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!::SetInformationJobObject(child_job,
                                   JobObjectExtendedLimitInformation,
                                   &job_info, sizeof(job_info)) ||
        !::AssignProcessToJobObject(child_job, ::GetCurrentProcess())) {
      ::CloseHandle(child_job);
      child_job = nullptr;
    }
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1160, 720);
  if (!window.Create(L"WebRTC Gateway", origin, size)) {
    if (child_job != nullptr) {
      ::CloseHandle(child_job);
    }
    if (single_instance_mutex != nullptr) {
      ::CloseHandle(single_instance_mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (child_job != nullptr) {
    ::CloseHandle(child_job);
  }
  if (single_instance_mutex != nullptr) {
    ::ReleaseMutex(single_instance_mutex);
    ::CloseHandle(single_instance_mutex);
  }
  return EXIT_SUCCESS;
}
