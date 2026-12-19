/* Shows IFileOpenDialog (filters: Nox backups, any file) and prints the chosen
   path and the file's first bytes as JSON. Argument "multi" or "folder". */
#define COBJMACROS
#include <windows.h>
#include <shobjidl.h>
#include <stdio.h>

int wmain(int argc, WCHAR **argv)
{
    IFileOpenDialog *dialog;
    IShellItemArray *items;
    COMDLG_FILTERSPEC filters[] = {{L"Nox backup (*.nox;*.zip)", L"*.nox;*.zip"}, {L"All files", L"*.*"}};
    FILEOPENDIALOGOPTIONS options;
    DWORD count, i;
    HRESULT hr;

    CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    hr = CoCreateInstance(&CLSID_FileOpenDialog, NULL, CLSCTX_INPROC_SERVER, &IID_IFileOpenDialog, (void **)&dialog);
    if (FAILED(hr)) { printf("{\"ok\":false,\"create\":\"%08lx\"}\n", hr); return 1; }
    IFileOpenDialog_GetOptions(dialog, &options);
    if (argc > 1 && !wcscmp(argv[1], L"multi")) options |= FOS_ALLOWMULTISELECT;
    if (argc > 1 && !wcscmp(argv[1], L"folder")) options |= FOS_PICKFOLDERS;
    else IFileOpenDialog_SetFileTypes(dialog, 2, filters);
    IFileOpenDialog_SetOptions(dialog, options);
    IFileOpenDialog_SetTitle(dialog, L"Choose your Nox backup");
    hr = IFileOpenDialog_Show(dialog, NULL);
    if (FAILED(hr)) { printf("{\"ok\":false,\"show\":\"%08lx\"}\n", hr); return 2; }
    IFileOpenDialog_GetResults(dialog, &items);
    IShellItemArray_GetCount(items, &count);
    printf("{\"ok\":true,\"items\":[");
    for (i = 0; i < count; i++)
    {
        IShellItem *item; WCHAR *path; char head[9] = {0}; DWORD read = 0; HANDLE file;
        IShellItemArray_GetItemAt(items, i, &item);
        IShellItem_GetDisplayName(item, SIGDN_FILESYSPATH, &path);
        file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
        if (file != INVALID_HANDLE_VALUE) { ReadFile(file, head, 8, &read, NULL); CloseHandle(file); }
        for (DWORD j = 0; j < read; j++) if (head[j] < 32 || head[j] > 126) head[j] = '.';
        printf("%s{\"path\":\"", i ? "," : "");
        for (WCHAR *c = path; *c; c++) { if (*c == '\\' || *c == '"') putchar('\\'); putchar(*c < 128 ? *c : '?'); }
        printf("\",\"opened\":%s,\"head\":\"%s\"}", file != INVALID_HANDLE_VALUE ? "true" : "false", head);
        CoTaskMemFree(path);
        IShellItem_Release(item);
    }
    printf("]}\n");
    return 0;
}
