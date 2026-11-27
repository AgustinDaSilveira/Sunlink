#include <assert.h>

// Inspect the real common-c input queue before starting its network thread.
#include "../moonlight-common/moonlight-common-c/src/InputStream.c"
#include "../Limelight/Input/RemoteCursorCapture.h"

int AppVersionQuad[4] = {7, 1, 0, -1};
CONNECTION_LISTENER_CALLBACKS ListenerCallbacks;
uint32_t SunshineFeatureFlags;

static PPACKET_HOLDER pop_input(void) {
    PPACKET_HOLDER holder = NULL;
    assert(LbqPollQueueElement(&packetQueue, (void**)&holder) == LBQ_SUCCESS);
    assert(holder->channelId == CTRL_CHANNEL_MOUSE);
    assert(holder->enetPacketFlags & ENET_PACKET_FLAG_RELIABLE);
    return holder;
}

static void expect_position(short x, short y) {
    PPACKET_HOLDER holder = pop_input();
    assert(LE32(holder->packet.header.magic) == MOUSE_MOVE_ABS_MAGIC);
    assert(BE16(holder->packet.mouseMoveAbs.x) == x && BE16(holder->packet.mouseMoveAbs.y) == y);
    assert(BE16(holder->packet.mouseMoveAbs.width) == 2751);
    assert(BE16(holder->packet.mouseMoveAbs.height) == 2063);
    free(holder);
}

static void expect_button(int action, int expected_button) {
    PPACKET_HOLDER holder = pop_input();
    assert(LE32(holder->packet.header.magic) == (unsigned)(action + 1));
    assert(holder->packet.mouseButton.button == expected_button);
    free(holder);
}

static void expect_key(short code, int action, int flags) {
    PPACKET_HOLDER holder = NULL;
    assert(LbqPollQueueElement(&packetQueue, (void**)&holder) == LBQ_SUCCESS);
    assert(holder->channelId == CTRL_CHANNEL_KEYBOARD);
    assert(holder->enetPacketFlags & ENET_PACKET_FLAG_RELIABLE);
    assert(LE32(holder->packet.keyboard.header.magic) == (unsigned)action);
    assert(LE16(holder->packet.keyboard.keyCode) == code);
    assert((unsigned char)holder->packet.keyboard.flags == flags);
    assert(holder->packet.keyboard.modifiers == 0);
    free(holder);
}

int main(void) {
    assert(LbqInitializeLinkedBlockingQueue(&packetQueue, MAX_QUEUED_INPUT_PACKETS) == 0);
    assert(LbqInitializeLinkedBlockingQueue(&packetHolderFreeList, MAX_QUEUED_INPUT_PACKETS) == 0);
    assert(PltCreateMutex(&batchedInputMutex) == 0);
    initialized = true;

    assert(LiSendMousePositionEvent(4, 6, 2752, 2064) == 0);
    assert(LiSendMousePositionEvent(12, 20, 2752, 2064) == 0);
    assert(LiSendMouseButtonEvent(BUTTON_ACTION_PRESS, BUTTON_LEFT) == 0);
    assert(LiSendMousePositionEvent(24, 30, 2752, 2064) == 0);
    assert(LiSendMousePositionEvent(35, 40, 2752, 2064) == 0);
    assert(LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, BUTTON_LEFT) == 0);
    assert(LiSendMousePositionEvent(100, 200, 2752, 2064) == 0);

    expect_position(12, 20);
    expect_button(BUTTON_ACTION_PRESS, BUTTON_LEFT);
    expect_position(35, 40);
    expect_button(BUTTON_ACTION_RELEASE, BUTTON_LEFT);
    expect_position(100, 200);
    assert(LbqGetItemCount(&packetQueue) == 0);

    assert(MLSetRemoteCursorHidden(true) == 0);
    assert(MLSetRemoteCursorShapeSubscription(true) == 0);
    assert(MLSetRemoteCursorHidden(false) == 0);
    assert(MLSetRemoteCursorShapeSubscription(false) == 0);
    expect_key(ML_CURSOR_CAPTURE_HIDE, KEY_ACTION_DOWN, ML_CURSOR_CAPTURE_FLAG);
    expect_key(ML_CURSOR_SHAPE_SUBSCRIBE, KEY_ACTION_DOWN, ML_CURSOR_CAPTURE_FLAG);
    expect_key(ML_CURSOR_CAPTURE_SHOW, KEY_ACTION_DOWN, ML_CURSOR_CAPTURE_FLAG);
    expect_key(ML_CURSOR_SHAPE_UNSUBSCRIBE, KEY_ACTION_DOWN, ML_CURSOR_CAPTURE_FLAG);

    assert(MLToggleStockSunshineCursor() == 0);
    expect_key((short)0x80A2, KEY_ACTION_DOWN, 0);
    expect_key((short)0x80A4, KEY_ACTION_DOWN, 0);
    expect_key((short)0x80A0, KEY_ACTION_DOWN, 0);
    expect_key((short)0x804E, KEY_ACTION_DOWN, 0);
    expect_key((short)0x804E, KEY_ACTION_UP, 0);
    expect_key((short)0x80A0, KEY_ACTION_UP, 0);
    expect_key((short)0x80A4, KEY_ACTION_UP, 0);
    expect_key((short)0x80A2, KEY_ACTION_UP, 0);
    assert(LbqGetItemCount(&packetQueue) == 0);

    assert(MLSendDesktopMouseButton(BUTTON_ACTION_RELEASE, BUTTON_LEFT) == 0);
    expect_button(BUTTON_ACTION_RELEASE, BUTTON_LEFT);
    SunshineFeatureFlags = ML_DESKTOP_BUTTON_FEATURE;
    assert(MLSendDesktopMouseButton(BUTTON_ACTION_RELEASE, BUTTON_LEFT) == 0);
    expect_button(BUTTON_ACTION_RELEASE, BUTTON_LEFT | ML_DESKTOP_BUTTON_FLAG);

    LbqSignalQueueShutdown(&packetQueue);
    LbqDestroyLinkedBlockingQueue(&packetQueue);
    LbqDestroyLinkedBlockingQueue(&packetHolderFreeList);
    PltDeleteMutex(&batchedInputMutex);
    puts("PASS actual common-c queue preserves absolute position, press, drag, release and post-click movement");
    puts("PASS cursor commands serialize on the reliable input channel with the extension marker");
    puts("PASS stock Sunshine toggle holds each modifier through one N press and releases every key");
    puts("PASS desktop-button marker is used only when advertised by the host");
    return 0;
}
