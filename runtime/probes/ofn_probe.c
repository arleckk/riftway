/* GetOpenFileNameW (or A with "a"); "multi" allows several files, "small" gives
   a 10-character buffer. Prints the result as JSON. */
#include <windows.h>
#include <commdlg.h>
#include <stdio.h>
#include <string.h>

static void json(const char *s) { for (; *s; s++) { if (*s == '\\' || *s == '"') putchar('\\'); putchar(*s); } }

int main(int argc, char **argv)
{
    BOOL ansi = 0, multi = 0, small = 0, ok;
    char bufA[2048] = "", titleA[260] = "", utf8[4096];
    WCHAR bufW[2048] = L"", titleW[260] = L"";
    DWORD size, i;
    for (int i = 1; i < argc; i++) { ansi |= !strcmp(argv[i], "a"); multi |= !strcmp(argv[i], "multi"); small |= !strcmp(argv[i], "small"); }
    size = small ? 10 : 2048;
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
        printf("]}\n");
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
        printf("]}\n");
    }
    (void)i;
    return 0;
}
