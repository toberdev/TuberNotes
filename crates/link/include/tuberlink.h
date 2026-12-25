// The C boundary of tuberlink (src/ffi.rs). Written by hand: keep it in step
// with the `extern "C"` functions and `#[repr(C)]` structs there.
//
// A link has threads of its own. Callbacks arrive on them, at any time, and
// have to come back at once. A `context` is handed back as it was given. Texts
// are UTF-8 and end in a zero. A key is 32 bytes, and the shared key 48.
#ifndef TUBERLINK_H
#define TUBERLINK_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum : uint32_t {
    TLFaultNone = 0,
    // Never reached, or lost on the way.
    TLFaultOffline = 1,
    // One of the two doesn't take the other for one of the person's.
    TLFaultStranger = 2,
    TLFaultMissing = 3,
    // Reached, and it couldn't answer.
    TLFaultRefused = 4,
    // The digits didn't match, or somebody said no.
    TLFaultDeclined = 5,
    // It is letting another iPad in just now.
    TLFaultBusy = 6,
} TLFault;

typedef struct TLLink TLLink;
typedef struct TLQuestion TLQuestion;
typedef struct TLNewcomer TLNewcomer;
typedef struct TLJoin TLJoin;

// Bytes the link made: free them with tl_bytes_free.
typedef struct {
    uint8_t *bytes;
    size_t count;
} TLBytes;

// `tag` is null when there is none.
typedef struct {
    const char *name;
    const char *tag;
} TLFile;

// Another iPad on the account. `address` is what its own tl_link_address said,
// or null.
typedef struct {
    uint8_t key[32];
    const char *address;
} TLOther;

typedef struct {
    void *context;
    // Another iPad wants something. Answer it once, from any thread.
    void (*asked)(void *context, TLQuestion *question);
    // A new iPad is here with its digits. Let it in or turn it away, once.
    void (*joining)(void *context, TLNewcomer *newcomer);
    // How that ended. Always follows `joining`, also when the new iPad gave up
    // before an answer: the newcomer still needs its one.
    void (*joined)(void *context, const uint8_t *key, TLFault outcome);
    // Somebody not among tl_link_set_others tried and was turned away. The
    // account may have a new iPad.
    void (*knocked)(void *context);
} TLHost;

void tl_bytes_free(TLBytes bytes);

// A fresh secret for an iPad, 32 bytes, and the key others know it by.
void tl_make_secret(uint8_t *out);
void tl_key(const uint8_t *secret, uint8_t *out);

// Starts listening. `shared` is null until this iPad has been let in. Null,
// with `fault` saying why, when `relay` isn't an address or there is no socket.
TLLink *tl_link_open(const uint8_t *secret, const char *relay, const uint8_t *shared, TLHost host, TLFault *fault);
// Ends everything under way, which calls back with TLFaultOffline, and then
// calls `done`. Nothing is called after that. Close it as the app goes to the
// background: the system takes its sockets.
void tl_link_close(TLLink *link, void *context, void (*done)(void *context));

// Where this iPad is now, as text, for the site to pass on.
TLBytes tl_link_address(const TLLink *link);
// The other iPads on the account. One no longer among them is cut off.
void tl_link_set_others(const TLLink *link, const TLOther *others, size_t count);
void tl_link_set_shared(const TLLink *link, const uint8_t *shared);
// The iPad was away and may be on another network.
void tl_link_woke(const TLLink *link);

// What another iPad has. `files` is good during the call.
void tl_list(const TLLink *link, const uint8_t *key, const char *folder, void *context,
             void (*done)(void *context, TLFault fault, const TLFile *files, size_t count));
void tl_read(const TLLink *link, const uint8_t *key, const char *path, void *context,
             void (*done)(void *context, TLFault fault, TLBytes bytes));

// A question, and its one answer. The path is good until then.
bool tl_question_is_list(const TLQuestion *question);
const char *tl_question_path(const TLQuestion *question);
void tl_answer_files(TLQuestion *question, const TLFile *files, size_t count);
void tl_answer_bytes(TLQuestion *question, const uint8_t *bytes, size_t count);
void tl_answer_missing(TLQuestion *question);
void tl_answer_refused(TLQuestion *question);

// A new iPad. The code is below a million: show six digits.
void tl_newcomer_key(const TLNewcomer *newcomer, uint8_t *out);
uint32_t tl_newcomer_code(const TLNewcomer *newcomer);
void tl_newcomer_let_in(TLNewcomer *newcomer, const uint8_t *shared);
void tl_newcomer_turn_away(TLNewcomer *newcomer);

// Asks another iPad to let this one in. `shown` brings the digits, and `done`
// comes once, always: with the shared key, or with a fault. Free the join when
// it is over, or before that to call it off.
TLJoin *tl_join(const TLLink *link, const uint8_t *key, void *context, void (*shown)(void *context, uint32_t code),
                void (*done)(void *context, TLFault fault, TLBytes shared));
void tl_join_confirm(const TLJoin *join);
void tl_join_free(TLJoin *join);

#endif
