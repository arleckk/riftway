/* GetOpenFileNameW (or A with "a"); "multi" allows several files, "small" gives
   a 10-character buffer. Prints the result as JSON. With "cancel" or "finder",
   Wine's own dialog is expected and acted on. */
#include <windows.h>
#include <commdlg.h>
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

static void json(const char *s) { for (; *s; s++) { if (*s == '\\' || *s == '"') putchar('\\'); putchar(*s); } }

int main(int argc, char **argv)
{
    BOOL ansi = 0, multi = 0, small = 0, ok;
    char bufA[2048] = "", titleA[260] = "", utf8[4096];
    WCHAR bufW[2048] = L"", titleW[260] = L"";
    DWORD size, i;
    for (int i = 1; i < argc; i++) { ansi |= !strcmp(argv[i], "a"); multi |= !strcmp(argv[i], "multi"); small |= !strcmp(argv[i], "small"); }
    size = small ? 10 : 2048;
    for (int i = 1; i < argc; i++)
    {
        watch_ansi = ansi;
        if (!strcmp(argv[i], "cancel")) watch_start("cancel");
        if (!strcmp(argv[i], "finder")) watch_start("finder");
    }
    if (ansi)
    {
        OPENFILENAMEA ofn = {sizeof(ofn)};
        ofn.lpstrFilter = "Nox backup\0*.nox;*.zip\0All files\0*.*\0";
        ofn.lpstrFile = bufA; ofn.nMaxFile = size; ofn.lpstrFileTitle = titleA; ofn.nMaxFileTitle = 260;
        ofn.Flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | (multi ? OFN_ALLOWMULTISELECT : 0);
        ok = GetOpenFileNameA(&ofn);
        printf("{\"api\":\"A\",\"ok\":%d,\"error\":%lu,\"offset\":%u,\"ext\":%u,\"title\":\"", ok, CommDlgExtendedError(), ofn.nFileOffset, ofn.nFileExtension);
        json(titleA); printf("\",\"file\":[");
        if (ok) for (char *p = bufA, first = 1; *p; p += strlen(p) + 1, first = 0) { printf(first ? "\"" : ",\""); json(p); printf("\""); }
        else if (small) printf("%u", *(WORD *)bufA);
        printf("]"); print_dialog(); printf("}\n");
    }
    else
    {
        OPENFILENAMEW ofn = {sizeof(ofn)};
        ofn.lpstrFilter = L"Nox backup\0*.nox;*.zip\0All files\0*.*\0";
        ofn.lpstrFile = bufW; ofn.nMaxFile = size; ofn.lpstrFileTitle = titleW; ofn.nMaxFileTitle = 260;
        ofn.Flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | (multi ? OFN_ALLOWMULTISELECT : 0);
        ok = GetOpenFileNameW(&ofn);
        WideCharToMultiByte(CP_UTF8, 0, titleW, -1, utf8, sizeof(utf8), NULL, NULL);
        printf("{\"api\":\"W\",\"ok\":%d,\"error\":%lu,\"offset\":%u,\"ext\":%u,\"title\":\"", ok, CommDlgExtendedError(), ofn.nFileOffset, ofn.nFileExtension);
        json(utf8); printf("\",\"file\":[");
        if (ok) for (WCHAR *p = bufW, first = 1; *p; p += wcslen(p) + 1, first = 0)
        { WideCharToMultiByte(CP_UTF8, 0, p, -1, utf8, sizeof(utf8), NULL, NULL); printf(first ? "\"" : ",\""); json(utf8); printf("\""); }
        else if (small) printf("%u", *(WORD *)bufW);
        printf("]"); print_dialog(); printf("}\n");
    }
    (void)i;
    return 0;
}
