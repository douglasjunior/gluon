#include "../overlay_policy.h"

#include <assert.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>

static void test_format_supported(void)
{
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_RGBA8_UNORM));
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_BGRA8_UNORM));
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_BGRA8_UNORM_SRGB));
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_RGB10A2_UNORM));
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_BGR10A2_UNORM));
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_RGBA16_FLOAT));

    assert(!gluon_overlay_format_supported(0));
    assert(!gluon_overlay_format_supported(1));
    assert(!gluon_overlay_format_supported(71));
    assert(!gluon_overlay_format_supported(82));
    assert(!gluon_overlay_format_supported(91));
    assert(!gluon_overlay_format_supported(95));
    assert(!gluon_overlay_format_supported(114));
    assert(!gluon_overlay_format_supported(116));
    assert(!gluon_overlay_format_supported(255));
}

static void test_is_overlay_shader(void)
{
    assert(gluon_overlay_is_overlay_shader("steamoverlay_vs"));
    assert(gluon_overlay_is_overlay_shader("steamoverlay_update_ps"));
    assert(gluon_overlay_is_overlay_shader("steamoverlay_update_ps_hdr10"));

    assert(!gluon_overlay_is_overlay_shader(NULL));
    assert(!gluon_overlay_is_overlay_shader(""));
    assert(!gluon_overlay_is_overlay_shader("steamoverlay"));
    assert(!gluon_overlay_is_overlay_shader("game_ps"));
}

static void test_select_pipeline_variant(void)
{
    assert(gluon_overlay_select_pipeline_variant(80, 115, false) == GLUON_PIPELINE_PASSTHROUGH);
    assert(gluon_overlay_select_pipeline_variant(80, 80, true) == GLUON_PIPELINE_PASSTHROUGH);
    assert(gluon_overlay_select_pipeline_variant(80, 999, true) == GLUON_PIPELINE_PASSTHROUGH);

    assert(gluon_overlay_select_pipeline_variant(80, 70, true) == GLUON_PIPELINE_SUBSTITUTE);
    assert(gluon_overlay_select_pipeline_variant(80, 81, true) == GLUON_PIPELINE_SUBSTITUTE);
    assert(gluon_overlay_select_pipeline_variant(80, 90, true) == GLUON_PIPELINE_SUBSTITUTE);
    assert(gluon_overlay_select_pipeline_variant(80, 94, true) == GLUON_PIPELINE_SUBSTITUTE);
    assert(gluon_overlay_select_pipeline_variant(80, 115, true) == GLUON_PIPELINE_SUBSTITUTE);
}

static void test_shader_for_format(void)
{
    const char *s1 = gluon_overlay_shader_for_format(81, "steamoverlay_update_ps");
    assert(s1 != NULL && strcmp(s1, "steamoverlay_update_ps_hdr10") == 0);

    const char *s2 = gluon_overlay_shader_for_format(115, "steamoverlay_update_ps");
    assert(s2 != NULL && strcmp(s2, "steamoverlay_update_ps_hdr10") == 0);

    assert(gluon_overlay_shader_for_format(70, "steamoverlay_update_ps") == NULL);
    assert(gluon_overlay_shader_for_format(80, "steamoverlay_update_ps") == NULL);
    assert(gluon_overlay_shader_for_format(90, "steamoverlay_update_ps") == NULL);
    assert(gluon_overlay_shader_for_format(94, "steamoverlay_update_ps") == NULL);
    assert(gluon_overlay_shader_for_format(115, "steamoverlay_update_ps_hdr10_pq") == NULL);
    assert(gluon_overlay_shader_for_format(115, NULL) == NULL);
}

static void test_should_block_event(void)
{
    static const uint32_t blocked_types[] = { 1, 3, 5, 6, 7, 10, 22, 25, 27 };
    static const uint32_t allowed_types[] = { 0, 2, 4, 8, 9, 11, 12, 13, 14, 15, 16, 17, 26, 40 };

    for (size_t i = 0; i < sizeof(blocked_types) / sizeof(blocked_types[0]); i++) {
        assert(!gluon_overlay_should_block_event(0, blocked_types[i]));
        assert(gluon_overlay_should_block_event(1, blocked_types[i]));
        assert(gluon_overlay_should_block_event(-1, blocked_types[i]));
    }
    for (size_t i = 0; i < sizeof(allowed_types) / sizeof(allowed_types[0]); i++) {
        assert(!gluon_overlay_should_block_event(0, allowed_types[i]));
        assert(!gluon_overlay_should_block_event(1, allowed_types[i]));
    }
}

static void test_should_trigger_metal3(void)
{
    assert(gluon_overlay_should_trigger_metal3(false, false));
    assert(!gluon_overlay_should_trigger_metal3(true, false));
    assert(!gluon_overlay_should_trigger_metal3(false, true));
    assert(!gluon_overlay_should_trigger_metal3(true, true));
}

int main(void)
{
    test_format_supported();
    test_is_overlay_shader();
    test_select_pipeline_variant();
    test_shader_for_format();
    test_should_block_event();
    test_should_trigger_metal3();
    puts("overlay_policy_test: all assertions passed");
    return 0;
}
