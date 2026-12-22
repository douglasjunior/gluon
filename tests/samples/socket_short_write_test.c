/*
 * Winsock short write sample: a non-blocking send() that the host socket takes only in part is completed in the
 * background, and select() must wait for it without an error. Wine keeps the rest of the data in a request of its own,
 * whose status has to be aligned whatever the size of the rest; uploads of the Rockstar Games Launcher end in this path.
 * For sixteen consecutive block sizes, so that the rest has every alignment, it fills a loopback connection until
 * send() would block, waits in select() while a second thread reads, and checks every byte.
 * Prints "socket_short_write: OK" and exits 0; otherwise the last line says what is wrong, and the exit code is 1.
 */
#include <winsock2.h>
#include <windows.h>
#include <stdio.h>

#define BLOCK_SIZES 16
/* More than both ends of a connection hold with these buffers, so that the host takes only a part of the first block. */
#define SMALLEST_BLOCK 1000000
#define SOCKET_BUFFER 65536
/* Bounds the fill: a send() that always takes everything never reaches the path under test. */
#define MAX_BLOCKS 20
/* Lets the sender reach select() before the reader makes room. */
#define READER_DELAY_MS 20
#define TIMEOUT_MS 10000

struct reader {
    SOCKET socket;
    int received;
    int first_bad; /* offset of the first wrong byte, or -1 */
};

static char block[SMALLEST_BLOCK + BLOCK_SIZES];

static char pattern(int offset) { return (char)((unsigned int)offset * 2654435761u >> 24); }

static int fail(const char *what, int block_size) {
    printf("socket_short_write: %s failed with error %d (blocks of %d bytes)\n", what, WSAGetLastError(), block_size);
    return 0;
}

static DWORD WINAPI read_all(void *arg) {
    static char data[65536];
    struct reader *reader = arg;
    int count;
    Sleep(READER_DELAY_MS);
    while ((count = recv(reader->socket, data, sizeof(data), 0)) > 0) {
        for (int i = 0; i < count && reader->first_bad < 0; i++)
            if (data[i] != pattern(reader->received + i)) reader->first_bad = reader->received + i;
        reader->received += count;
    }
    return 0;
}

static BOOL connect_pair(SOCKET *sender, SOCKET *receiver) {
    struct sockaddr_in address = {0};
    int length = sizeof(address), buffer = SOCKET_BUFFER;
    u_long nonblocking = 1;
    SOCKET listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    BOOL connected;
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    *sender = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    *receiver = INVALID_SOCKET;
    /* The accepted socket inherits the receive buffer of the listener. */
    connected = !setsockopt(listener, SOL_SOCKET, SO_RCVBUF, (char *)&buffer, sizeof(buffer)) &&
                !setsockopt(*sender, SOL_SOCKET, SO_SNDBUF, (char *)&buffer, sizeof(buffer)) &&
                !bind(listener, (struct sockaddr *)&address, sizeof(address)) && !listen(listener, 1) &&
                !getsockname(listener, (struct sockaddr *)&address, &length) &&
                !connect(*sender, (struct sockaddr *)&address, sizeof(address)) &&
                (*receiver = accept(listener, NULL, NULL)) != INVALID_SOCKET &&
                !ioctlsocket(*sender, FIONBIO, &nonblocking);
    closesocket(listener);
    return connected;
}

/* Sends blocks until the socket would block. Returns the bytes send() accepted, or -1. */
static int fill(SOCKET sender, int block_size) {
    int sent = 0;
    for (int i = 0; i < MAX_BLOCKS; i++) {
        int count;
        for (int j = 0; j < block_size; j++) block[j] = pattern(sent + j);
        count = send(sender, block, block_size, 0);
        if (count < 0) return WSAGetLastError() == WSAEWOULDBLOCK ? sent : -1;
        sent += count;
    }
    WSASetLastError(0);
    return -1;
}

static int check_block_size(int block_size) {
    struct reader reader = {INVALID_SOCKET, 0, -1};
    struct timeval timeout = {TIMEOUT_MS / 1000, 0};
    SOCKET sender;
    HANDLE thread;
    fd_set writable;
    int sent, ready;

    if (!connect_pair(&sender, &reader.socket)) return fail("connecting", block_size);
    if ((sent = fill(sender, block_size)) <= 0) return fail("filling the socket", block_size);
    if (!(thread = CreateThread(NULL, 0, read_all, &reader, 0, NULL))) return fail("CreateThread", block_size);
    FD_ZERO(&writable);
    FD_SET(sender, &writable);
    ready = select(0, NULL, &writable, NULL, &timeout);
    if (ready < 0) return fail("select", block_size);
    if (ready != 1) return fail("waiting for room", block_size);
    shutdown(sender, SD_SEND);
    if (WaitForSingleObject(thread, TIMEOUT_MS) != WAIT_OBJECT_0) return fail("reading to the end", block_size);
    CloseHandle(thread);
    closesocket(sender);
    closesocket(reader.socket);
    if (reader.received != sent || reader.first_bad >= 0) {
        printf("socket_short_write: sent %d bytes, received %d, first wrong byte at %d (blocks of %d bytes)\n", sent,
               reader.received, reader.first_bad, block_size);
        return 0;
    }
    return 1;
}

int main(void) {
    WSADATA data;
    if (WSAStartup(MAKEWORD(2, 2), &data)) return 1;
    for (int i = 0; i < BLOCK_SIZES; i++)
        if (!check_block_size(SMALLEST_BLOCK + i)) return 1;
    printf("socket_short_write: OK\n");
    return 0;
}
