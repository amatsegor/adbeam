// C ABI of WirelessADBBridge: the Wireless ADB logic (PairingModel) for a native UI written in another language.
// The same ABI on every OS: WirelessADBBridge.dll (Windows), libWirelessADBBridge.so (Linux),
// libWirelessADBBridge.dylib (macOS). The JSON schemas are ViewState and PairingModel.Action in WirelessADBCore.
//
// Strings are UTF-8 and NUL-terminated. Input strings are borrowed for the call. Returned char * and uint8_t *
// belong to the caller: release them with wadb_free.
// Threading: everything except wadb_abi_version, wadb_free and wadb_qr_modules must be called on the main (UI)
// thread, the thread that first loaded the library (on Windows the host pumps the main queue, see below).
#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct wadb_model wadb_model; // opaque

// Called on the main thread with the ViewState JSON, which is valid only during the call.
typedef void (*wadb_listener)(void *context, const char *view_state_json);

int32_t     wadb_abi_version(void);  // 2; hosts refuse to start on a mismatch
void        wadb_free(void *p);      // releases anything the bridge returned; NULL is fine

// Lifecycle
wadb_model *wadb_create(char **error); // NULL + *error (wadb_free it) when not on the main thread; error may be NULL
void        wadb_start(wadb_model *m); // finds adb, then polls until wadb_stop
void        wadb_stop(wadb_model *m);  // stops polling; also clears the listener
void        wadb_destroy(wadb_model *m); // stops and releases the model; m is invalid afterwards

// Main queue (Windows only; the host waits on the handle and drains on the UI thread)
void       *wadb_main_queue_handle(void); // Windows: Win32 event HANDLE, never closed by the caller; NULL elsewhere
void        wadb_drain_main_queue(void);  // Windows: runs queued main-queue work; no-op elsewhere

// State
// cb fires at once, then whenever the ViewState JSON changes (at most once per main-queue turn, and only when
// the JSON differs from the last one sent). NULL cb turns it off.
void        wadb_set_listener(wadb_model *m, wadb_listener cb, void *context);
char       *wadb_view_state(wadb_model *m); // ViewState JSON (pull, e.g. at start); NULL for a NULL model

// Actions
// action_json is one PairingModel.Action, e.g. {"scanNow":{}} or {"pairCode":{"serviceId":"…","code":"123456"}}.
// Returns NULL when done, else one JSON object:
//   {"error":"…"}   action_json is not an Action (a bug in the host)
//   {"ignored":"…"} the action no longer applies (stale id, busy, not a 6-digit code); for debug output only
//   {"copy":"…"}    put the text on the clipboard (copyPayload)
char       *wadb_perform(wadb_model *m, const char *action_json);

// QR code (any thread)
// The modules of text's QR code (pass ViewState.qr.payload): *out_size = side length in modules, and the result
// holds out_size * out_size bytes, row-major (index y * size + x), 1 = dark, 0 = light. Error correction M.
// No quiet zone: draw a light border of 4 modules around it. NULL and *out_size = 0 for NULL or empty text,
// or text too long for a QR code.
uint8_t    *wadb_qr_modules(const char *text, int32_t *out_size);

#ifdef __cplusplus
}
#endif
