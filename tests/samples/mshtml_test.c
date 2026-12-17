/*
 * Minimal Wine/mingw sample that creates an HTML document through mshtml, lets it load and reads its body. mshtml
 * creates the document only when Wine finds Wine Gecko (the engine behind mshtml and ieframe), so this is what a
 * program that embeds an HTML view needs; the 32-bit and 64-bit builds use the 32-bit and 64-bit Gecko.
 */
#define COBJMACROS
#include <windows.h>
#include <initguid.h> /* defines the GUIDs the headers below declare: libuuid has no CLSID_HTMLDocument */
#include <mshtml.h>
#include <stdio.h>

#define READY_TIMEOUT_MS 10000
#define POLL_MS          20

int main(void) {
    HRESULT hr = CoInitialize(NULL);
    if (FAILED(hr)) {
        fprintf(stderr, "CoInitialize failed: %08lx\n", (unsigned long)hr);
        return 1;
    }

    IHTMLDocument2 *doc = NULL;
    hr = CoCreateInstance(&CLSID_HTMLDocument, NULL, CLSCTX_INPROC_SERVER, &IID_IHTMLDocument2, (void **)&doc);
    if (FAILED(hr)) {
        fprintf(stderr, "CoCreateInstance(CLSID_HTMLDocument) failed: %08lx\n", (unsigned long)hr);
        return 1;
    }

    IPersistStreamInit *init = NULL;
    hr = IHTMLDocument2_QueryInterface(doc, &IID_IPersistStreamInit, (void **)&init);
    if (SUCCEEDED(hr)) {
        hr = IPersistStreamInit_InitNew(init);
        IPersistStreamInit_Release(init);
    }
    if (FAILED(hr)) {
        fprintf(stderr, "IPersistStreamInit::InitNew failed: %08lx\n", (unsigned long)hr);
        return 1;
    }

    /* The new document loads about:blank through Wine Gecko asynchronously: pump messages until it is complete. A
     * document that never completes means Gecko did not load it, which fails the sample. */
    int complete = 0;
    for (int waited = 0; !complete && waited < READY_TIMEOUT_MS; waited += POLL_MS) {
        MSG msg;
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        BSTR state = NULL;
        if (SUCCEEDED(IHTMLDocument2_get_readyState(doc, &state)) && state) {
            complete = !wcscmp(state, L"complete");
            SysFreeString(state);
        }
        if (!complete) Sleep(POLL_MS);
    }
    if (!complete) {
        fprintf(stderr, "the document was not complete after %d ms\n", READY_TIMEOUT_MS);
        return 1;
    }

    IHTMLElement *body = NULL;
    hr = IHTMLDocument2_get_body(doc, &body);
    if (FAILED(hr) || !body) {
        fprintf(stderr, "IHTMLDocument2::get_body failed: %08lx\n", (unsigned long)hr);
        return 1;
    }
    IHTMLElement_Release(body);
    IHTMLDocument2_Release(doc);
    CoUninitialize();
    printf("gluon-mshtml-ok\n");
    return 0;
}
