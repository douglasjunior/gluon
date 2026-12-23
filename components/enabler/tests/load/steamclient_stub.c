/* Stands in for steamclient.dylib: code and a C string, the sections the enabler asks of it. */
const char *steamclient_stub(void);
const char *steamclient_stub(void) {
    return "gluon load test";
}
