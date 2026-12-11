/*
 * Win32 text metrics sample. Wine derives dialog units, text extents and so the size of every dialog and message box
 * from the average character width of the dialog font, which needs FreeType and Wine's fonts. Without them the width
 * is 0 and a dialog opens 1 px wide. Checks the dialog base units, the metrics of the dialog fonts and the size of a
 * real (hidden) dialog, and prints "text_metrics: OK" when all are usable.
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>

#define DIALOG_WIDTH_UNITS 200
#define DIALOG_HEIGHT_UNITS 100
/* A dialog unit is at least one pixel, so a working font makes the window at least as large as its units. */
#define MIN_DIALOG_WIDTH DIALOG_WIDTH_UNITS
#define MIN_DIALOG_HEIGHT DIALOG_HEIGHT_UNITS

static int check_font(const wchar_t *face) {
    HDC dc = CreateCompatibleDC(NULL);
    HFONT font = CreateFontW(-11, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                             CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY, DEFAULT_PITCH | FF_DONTCARE, face);
    HGDIOBJ old = SelectObject(dc, font);
    TEXTMETRICW tm = {0};
    SIZE extent = {0};
    const wchar_t text[] = L"Device Selection";
    int ok = GetTextMetricsW(dc, &tm) && GetTextExtentPoint32W(dc, text, (int)wcslen(text), &extent) &&
             tm.tmAveCharWidth > 0 && tm.tmHeight > 0 && extent.cx > 0;
    printf("text_metrics: %ls avg char width %ld, height %ld, \"%ls\" width %ld\n", face, tm.tmAveCharWidth,
           tm.tmHeight, text, extent.cx);
    SelectObject(dc, old);
    DeleteObject(font);
    DeleteDC(dc);
    return ok;
}

/* Appends a NUL-terminated wide string to a dialog template and returns the position after it. */
static WORD *put_string(WORD *at, const wchar_t *s) {
    size_t length = wcslen(s) + 1;
    memcpy(at, s, length * sizeof(WORD));
    return at + length;
}

/* Creates a hidden dialog sized in dialog units with the "MS Shell Dlg" font, as games' launchers do. */
static int check_dialog(void) {
    WORD template_buffer[64] = {0};
    DLGTEMPLATE *header = (DLGTEMPLATE *)template_buffer;
    header->style = WS_POPUP | WS_CAPTION | DS_SETFONT | DS_MODALFRAME;
    header->cx = DIALOG_WIDTH_UNITS;
    header->cy = DIALOG_HEIGHT_UNITS;
    WORD *at = template_buffer + sizeof(DLGTEMPLATE) / sizeof(WORD);
    *at++ = 0; /* no menu */
    *at++ = 0; /* default class */
    at = put_string(at, L"Device Selection");
    *at++ = 8; /* font point size */
    put_string(at, L"MS Shell Dlg");

    HWND dialog = CreateDialogIndirectW(GetModuleHandleW(NULL), header, NULL, NULL);
    RECT rect;
    if (!dialog || !GetWindowRect(dialog, &rect)) {
        printf("text_metrics: cannot create the dialog (error %lu)\n", GetLastError());
        return 0;
    }
    DestroyWindow(dialog);
    long width = rect.right - rect.left, height = rect.bottom - rect.top;
    printf("text_metrics: a %dx%d dialog unit dialog is %ldx%ld px\n", DIALOG_WIDTH_UNITS, DIALOG_HEIGHT_UNITS, width,
           height);
    return width >= MIN_DIALOG_WIDTH && height >= MIN_DIALOG_HEIGHT;
}

int main(void) {
    LONG units = GetDialogBaseUnits();
    printf("text_metrics: dialog base units %d x %d\n", LOWORD(units), HIWORD(units));
    int ok = LOWORD(units) > 0 && HIWORD(units) > 0;
    ok = check_font(L"MS Shell Dlg") && ok;
    ok = check_font(L"Tahoma") && ok;
    ok = check_dialog() && ok;
    puts(ok ? "text_metrics: OK" : "text_metrics: FAILED");
    return ok ? 0 : 1;
}
