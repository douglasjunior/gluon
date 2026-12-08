#ifndef GLUON_OVERLAY_PIPELINE_VARIANTS_H
#define GLUON_OVERLAY_PIPELINE_VARIANTS_H

#import <Metal/Metal.h>

/* Installs hooks to create and cache overlay render pipeline variants matching target drawable formats. */
void gluon_overlay_install_pipeline_variants(id<MTLDevice> device, Class command_buffer_class);

#endif
