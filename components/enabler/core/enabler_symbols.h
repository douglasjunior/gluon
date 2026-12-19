#ifndef GLUON_ENABLER_SYMBOLS_H
#define GLUON_ENABLER_SYMBOLS_H

/* The address of symbol when dyld resolves it to the image at image_path; NULL when it resolves to another image or
 * not at all. Uses only dlsym and dladdr, which the image-added callback may call (dlopen there could deadlock). */
void *enabler_symbol_in_image(const char *symbol, const char *image_path);

#endif
