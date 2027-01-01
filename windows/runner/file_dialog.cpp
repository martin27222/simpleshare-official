// WHAT: Umsetzung von `file_dialog.h` über COM (`IFileOpenDialog`, `IShellItemArray`).
// WHY: Zweck und Grenzen stehen einmal in `file_dialog.h`.
#include "runner/file_dialog.h"

#include <shobjidl.h>

namespace {

std::optional<std::wstring> item_path(IShellItem* item) {
  PWSTR raw = nullptr;
  if (FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &raw))) {
    return std::nullopt;
  }
  std::wstring path = raw;
  CoTaskMemFree(raw);
  return path;
}

/// Zeigt den Dialog mit [options]; `nullptr` bei Abbruch oder Fehler.
IFileOpenDialog* show(HWND owner, FILEOPENDIALOGOPTIONS options,
                      const std::optional<std::wstring>& initial) {
  IFileOpenDialog* dialog = nullptr;
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&dialog)))) {
    return nullptr;
  }
  FILEOPENDIALOGOPTIONS current = 0;
  dialog->GetOptions(&current);
  dialog->SetOptions(current | options | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST);
  IShellItem* folder = nullptr;
  if (initial.has_value() &&
      SUCCEEDED(SHCreateItemFromParsingName(initial->c_str(), nullptr, IID_PPV_ARGS(&folder)))) {
    dialog->SetFolder(folder);
    folder->Release();
  }
  if (FAILED(dialog->Show(owner))) {
    dialog->Release();
    return nullptr;
  }
  return dialog;
}

}  // namespace

std::vector<std::wstring> choose_files(HWND owner) {
  std::vector<std::wstring> paths;
  IFileOpenDialog* dialog =
      show(owner, FOS_ALLOWMULTISELECT | FOS_FILEMUSTEXIST, std::nullopt);
  IShellItemArray* items = nullptr;
  if (dialog == nullptr || FAILED(dialog->GetResults(&items))) {
    if (dialog != nullptr) {
      dialog->Release();
    }
    return paths;
  }
  DWORD count = 0;
  items->GetCount(&count);
  for (DWORD i = 0; i < count; i++) {
    IShellItem* item = nullptr;
    if (SUCCEEDED(items->GetItemAt(i, &item))) {
      const std::optional<std::wstring> path = item_path(item);
      if (path.has_value()) {
        paths.push_back(*path);
      }
      item->Release();
    }
  }
  items->Release();
  dialog->Release();
  return paths;
}

std::optional<std::wstring> choose_folder(HWND owner, const std::optional<std::wstring>& initial) {
  IFileOpenDialog* dialog = show(owner, FOS_PICKFOLDERS, initial);
  IShellItem* item = nullptr;
  std::optional<std::wstring> path;
  if (dialog != nullptr && SUCCEEDED(dialog->GetResult(&item))) {
    path = item_path(item);
    item->Release();
  }
  if (dialog != nullptr) {
    dialog->Release();
  }
  return path;
}
