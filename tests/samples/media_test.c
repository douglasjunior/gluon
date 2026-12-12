/*
 * Media decoding sample. Wine decodes video and audio in winegstreamer, which needs the GStreamer backend of the
 * runtime; without it the first call into the media code aborts with "unimplemented function
 * winegstreamer.dll.winegstreamer_create_wm_sync_reader". Decodes a whole clip through one of the two APIs games use
 * and prints "media_test: OK ..." when it produced the expected number of video frames and some audio, both with
 * real (not all-zero) content.
 *
 *   media_test.exe mf <file> <min frames>   Media Foundation source reader
 *   media_test.exe wm <file> <min frames>   Windows Media sync reader (wmvcore), the path of games that play WMV
 *
 * The clips are tests/samples/media/clip.mpg (MPEG-1 video, MP2 audio) and clip.wmv (WMV2 video, WMA2 audio).
 */
#define COBJMACROS
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <nserror.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wmsdk.h>

/* A broken backend can wait forever inside a read, so a watchdog ends the sample with a message instead. */
#define TIMEOUT_MS 60000
#define MAX_READS 1000
#define MAX_OUTPUTS 8

struct counts {
    int video_frames;
    int audio_samples;
};

static DWORD WINAPI watchdog(void *unused) {
    (void)unused;
    Sleep(TIMEOUT_MS);
    printf("media_test: FAIL timed out after %d s\n", TIMEOUT_MS / 1000);
    fflush(stdout);
    ExitProcess(1);
}

static int has_content(const BYTE *data, DWORD length) {
    for (DWORD i = 0; i < length; i++) {
        if (data[i]) return 1;
    }
    return 0;
}

/* Counts a buffer as a sample of the stream when it holds something other than zeros. */
static int mf_buffer_has_content(IMFSample *sample) {
    IMFMediaBuffer *buffer = NULL;
    BYTE *data = NULL;
    DWORD length = 0;
    int content = 0;

    if (FAILED(IMFSample_ConvertToContiguousBuffer(sample, &buffer))) return 0;
    if (SUCCEEDED(IMFMediaBuffer_Lock(buffer, &data, NULL, &length))) {
        content = has_content(data, length);
        IMFMediaBuffer_Unlock(buffer);
    }
    IMFMediaBuffer_Release(buffer);
    return content;
}

/* The source decodes to what GStreamer produces (I420 or NV12 video, float PCM audio); the reader only converts
 * formats when asked to enable video processing, which games' own movie players do not rely on. */
static int mf_stream_is_decoded(IMFSourceReader *reader, DWORD stream, REFGUID major, const char *name) {
    IMFMediaType *type = NULL;
    GUID got = {0};
    HRESULT hr = IMFSourceReader_GetCurrentMediaType(reader, stream, &type);

    if (SUCCEEDED(hr)) {
        hr = IMFMediaType_GetMajorType(type, &got);
        IMFMediaType_Release(type);
    }
    if (FAILED(hr) || !IsEqualGUID(&got, major)) {
        printf("media_test: FAIL no %s stream: 0x%08lx\n", name, (unsigned long)hr);
        return 0;
    }
    return 1;
}

/* Reads one stream to its end and returns how many samples had content, or -1 on an error. */
static int mf_read_stream(IMFSourceReader *reader, DWORD stream, const char *name) {
    int samples = 0;

    for (int i = 0; i < MAX_READS; i++) {
        DWORD flags = 0;
        IMFSample *sample = NULL;
        HRESULT hr = IMFSourceReader_ReadSample(reader, stream, 0, NULL, &flags, NULL, &sample);

        if (FAILED(hr)) {
            printf("media_test: FAIL reading %s: 0x%08lx\n", name, (unsigned long)hr);
            return -1;
        }
        if (sample) {
            if (mf_buffer_has_content(sample)) samples++;
            IMFSample_Release(sample);
        }
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    }
    return samples;
}

static int run_mf(const wchar_t *path, struct counts *counts) {
    IMFSourceReader *reader = NULL;
    HRESULT hr = MFStartup(MF_VERSION, MFSTARTUP_FULL);

    if (FAILED(hr)) {
        printf("media_test: FAIL MFStartup 0x%08lx\n", (unsigned long)hr);
        return 0;
    }
    hr = MFCreateSourceReaderFromURL(path, NULL, &reader);
    if (FAILED(hr)) {
        printf("media_test: FAIL MFCreateSourceReaderFromURL 0x%08lx\n", (unsigned long)hr);
        return 0;
    }
    if (!mf_stream_is_decoded(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, &MFMediaType_Video, "video") ||
        !mf_stream_is_decoded(reader, MF_SOURCE_READER_FIRST_AUDIO_STREAM, &MFMediaType_Audio, "audio")) {
        return 0;
    }
    counts->video_frames = mf_read_stream(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, "video");
    counts->audio_samples = mf_read_stream(reader, MF_SOURCE_READER_FIRST_AUDIO_STREAM, "audio");
    IMFSourceReader_Release(reader);
    MFShutdown();
    return counts->video_frames >= 0 && counts->audio_samples >= 0;
}

typedef HRESULT(WINAPI *create_sync_reader_fn)(IUnknown *, DWORD, IWMSyncReader **);

static int wm_output_is_video(IWMSyncReader *reader, DWORD output) {
    IWMOutputMediaProps *props = NULL;
    WM_MEDIA_TYPE *type;
    DWORD size = 0;
    int video = 0;

    if (FAILED(IWMSyncReader_GetOutputProps(reader, output, &props))) return -1;
    IWMOutputMediaProps_GetMediaType(props, NULL, &size);
    type = HeapAlloc(GetProcessHeap(), 0, size);
    if (type && SUCCEEDED(IWMOutputMediaProps_GetMediaType(props, type, &size))) {
        video = IsEqualGUID(&type->majortype, &WMMEDIATYPE_Video);
    } else {
        video = -1;
    }
    HeapFree(GetProcessHeap(), 0, type);
    IWMOutputMediaProps_Release(props);
    return video;
}

/* Fills `is_video` with the kind of each of the reader's outputs; 0 when one cannot be told. */
static int wm_classify_outputs(IWMSyncReader *reader, DWORD outputs, int is_video[MAX_OUTPUTS]) {
    if (outputs > MAX_OUTPUTS) {
        printf("media_test: FAIL %lu outputs, at most %d are handled\n", (unsigned long)outputs, MAX_OUTPUTS);
        return 0;
    }
    for (DWORD output = 0; output < outputs; output++) {
        is_video[output] = wm_output_is_video(reader, output);
        if (is_video[output] < 0) {
            printf("media_test: FAIL media type of output %lu\n", (unsigned long)output);
            return 0;
        }
    }
    return 1;
}

static int run_wm(const wchar_t *path, struct counts *counts) {
    create_sync_reader_fn create = (create_sync_reader_fn)GetProcAddress(LoadLibraryW(L"wmvcore.dll"),
                                                                         "WMCreateSyncReader");
    IWMSyncReader *reader = NULL;
    DWORD outputs = 0;
    int is_video[MAX_OUTPUTS] = {0};
    HRESULT hr;

    if (!create || FAILED(hr = create(NULL, 0, &reader))) {
        printf("media_test: FAIL WMCreateSyncReader\n");
        return 0;
    }
    if (FAILED(hr = IWMSyncReader_Open(reader, path)) || FAILED(hr = IWMSyncReader_GetOutputCount(reader, &outputs))) {
        printf("media_test: FAIL opening the clip 0x%08lx\n", (unsigned long)hr);
        return 0;
    }
    if (!wm_classify_outputs(reader, outputs, is_video)) return 0;
    for (int i = 0; i < MAX_READS; i++) {
        INSSBuffer *buffer = NULL;
        QWORD time = 0, duration = 0;
        DWORD flags = 0, output = 0, length = 0;
        WORD stream = 0;
        BYTE *data = NULL;

        hr = IWMSyncReader_GetNextSample(reader, 0, &buffer, &time, &duration, &flags, &output, &stream);
        if (hr == NS_E_NO_MORE_SAMPLES) break;
        if (FAILED(hr)) {
            printf("media_test: FAIL GetNextSample 0x%08lx\n", (unsigned long)hr);
            return 0;
        }
        if (SUCCEEDED(INSSBuffer_GetBufferAndLength(buffer, &data, &length)) && has_content(data, length)) {
            if (output < outputs && is_video[output]) counts->video_frames++;
            else counts->audio_samples++;
        }
        INSSBuffer_Release(buffer);
    }
    IWMSyncReader_Close(reader);
    IWMSyncReader_Release(reader);
    return 1;
}

int main(int argc, char **argv) {
    wchar_t path[MAX_PATH];
    struct counts counts = {0, 0};
    int min_frames, ok;
    int use_mf = argc == 4 && !strcmp(argv[1], "mf");

    if (!use_mf && !(argc == 4 && !strcmp(argv[1], "wm"))) {
        printf("usage: media_test.exe mf|wm <file> <min frames>\n");
        return 2;
    }
    min_frames = atoi(argv[3]);
    MultiByteToWideChar(CP_UTF8, 0, argv[2], -1, path, MAX_PATH);
    CloseHandle(CreateThread(NULL, 0, watchdog, NULL, 0, NULL));
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    ok = use_mf ? run_mf(path, &counts) : run_wm(path, &counts);
    if (!ok) return 1;
    if (counts.video_frames < min_frames || counts.audio_samples < 1) {
        printf("media_test: FAIL %d video frames (expected at least %d), %d audio samples\n", counts.video_frames,
               min_frames, counts.audio_samples);
        return 1;
    }
    printf("media_test: OK %d video frames, %d audio samples\n", counts.video_frames, counts.audio_samples);
    return 0;
}
