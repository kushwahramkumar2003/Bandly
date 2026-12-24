#include <libproc.h>
#include <string.h>
static inline int bandly_path(const void *bytes, size_t size, char *path, uint32_t capacity) {
    audit_token_t token;
    if (size != sizeof(token)) return -1;
    memcpy(&token, bytes, sizeof(token));
    return proc_pidpath_audittoken(&token, path, capacity);
}
