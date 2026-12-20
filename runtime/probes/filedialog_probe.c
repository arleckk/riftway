/* Shows IFileOpenDialog (filters: Nox backups, any file) and prints the chosen
   path and the file's first bytes as JSON. Argument "multi" or "folder"; with
   "cancel" or "finder", Wine's own dialog is expected and acted on. */
#define COBJMACROS
#include <windows.h>
#include <shobjidl.h>
#include <stdio.h>
#include <string.h>

/* Wine's own dialog, when it shows: "cancel" reads it and cancels it, "finder"
   presses its Finder button (the Help button's place, pshHelp). */
static const char *watch_mode;
static BOOL watch_ansi;  /* an OPENFILENAMEA dialog answers CDM_ messages in ANSI */
static volatile LONG dialog_seen;
static char dialog_button[64], dialog_folder[MAX_PATH * 3];

static BOOL CALLBACK find_dialog(HWND hwnd, LPARAM found)
{
    WCHAR class_name[16];
    DWORD pid;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid != GetCurrentProcessId() || !IsWindowVisible(hwnd)) return TRUE;
    GetClassNameW(hwnd, class_name, 16);
    if (wcscmp(class_name, L"#32770")) return TRUE;
    *(HWND *)found = hwnd;
    return FALSE;
}

/* "finder" presses Finder once; if Wine's dialog comes back (the panel sent
   the user back to it), it is read and cancelled like "cancel" does. */
static DWORD WINAPI watch(void *unused)
{
    BOOL pressed = FALSE;
    for (int i = 0; i < 300; i++)
    {
        HWND dialog = NULL;
        WCHAR text[64], folder[MAX_PATH];
        char folderA[MAX_PATH];
        Sleep(100);
        EnumWindows(find_dialog, (LPARAM)&dialog);
        if (!dialog) continue;
        Sleep(300);  /* let it finish showing its folder */
        if (!IsWindowVisible(dialog)) continue;
        InterlockedExchange(&dialog_seen, 1);
        GetDlgItemTextW(dialog, 0x040e, text, 64);
        WideCharToMultiByte(CP_UTF8, 0, text, -1, dialog_button, sizeof(dialog_button), NULL, NULL);
        if (watch_ansi)
        {
            if (SendMessageA(dialog, 0x0466 /* CDM_GETFOLDERPATH */, MAX_PATH, (LPARAM)folderA) > 0)
            {
                MultiByteToWideChar(CP_ACP, 0, folderA, -1, folder, MAX_PATH);
                WideCharToMultiByte(CP_UTF8, 0, folder, -1, dialog_folder, sizeof(dialog_folder), NULL, NULL);
            }
        }
        else if (SendMessageW(dialog, 0x0466 /* CDM_GETFOLDERPATH */, MAX_PATH, (LPARAM)folder) > 0)
            WideCharToMultiByte(CP_UTF8, 0, folder, -1, dialog_folder, sizeof(dialog_folder), NULL, NULL);
        if (!strcmp(watch_mode, "finder") && !pressed)
        {
            pressed = TRUE;
            PostMessageW(dialog, WM_COMMAND, MAKEWPARAM(0x040e, BN_CLICKED), (LPARAM)GetDlgItem(dialog, 0x040e));
            Sleep(1000);
            continue;
        }
        PostMessageW(dialog, WM_COMMAND, MAKEWPARAM(IDCANCEL, BN_CLICKED), 0);
        return 0;
    }
    return 0;
}

static void watch_start(const char *mode)
{
    watch_mode = mode;
    CloseHandle(CreateThread(NULL, 0, watch, NULL, 0, NULL));
}

static void print_json_string(const char *s)
{
    putchar('"');
    for (; *s; s++) { if (*s == '\\' || *s == '"') putchar('\\'); putchar(*s); }
    putchar('"');
}

static void print_dialog(void)
{
    printf(",\"wine_dialog\":%s,\"button\":", dialog_seen ? "true" : "false");
    print_json_string(dialog_button);
    printf(",\"wine_folder\":");
    print_json_string(dialog_folder);
}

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
    for (int a = 1; a < argc; a++)
    {
        if (!wcscmp(argv[a], L"cancel")) watch_start("cancel");
        if (!wcscmp(argv[a], L"finder")) watch_start("finder");
    }
    hr = IFileOpenDialog_Show(dialog, NULL);
    if (FAILED(hr))
    {
        IShellItem *folder;
        WCHAR *path = NULL;
        char utf8[MAX_PATH * 3] = "";
        if (SUCCEEDED(IFileOpenDialog_GetFolder(dialog, &folder)))
        {
            IShellItem_GetDisplayName(folder, SIGDN_FILESYSPATH, &path);
            if (path) WideCharToMultiByte(CP_UTF8, 0, path, -1, utf8, sizeof(utf8), NULL, NULL);
            CoTaskMemFree(path);
            IShellItem_Release(folder);
        }
        printf("{\"ok\":false,\"show\":\"%08lx\",\"folder\":", hr);
        print_json_string(utf8);
        print_dialog();
        printf("}\n");
        return 2;
    }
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
    printf("]");
    print_dialog();
    printf("}\n");
    return 0;
}
