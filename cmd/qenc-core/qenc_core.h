#ifndef QENC_CORE_H
#define QENC_CORE_H

#include <stdint.h>

/* Functions returning char* give "CODE" on failure, or "OK" optionally followed
 * by newline-separated values. Release every returned string with qenc_free.
 * Paths are UTF-8. An empty keyC means only two private keys are supplied. */

#ifdef __cplusplus
extern "C" {
#endif

void qenc_free(char *s);

uint64_t qenc_task_new(void);
void qenc_task_free(uint64_t task);
void qenc_task_cancel(uint64_t task);
void qenc_task_progress(uint64_t task, int64_t *done, int64_t *total);

char *qenc_public_info(char *path);   /* fingerprint, id0, id1, id2 */
char *qenc_private_info(char *path);  /* public key id */
char *qenc_cipher_info(char *path);   /* fingerprint, id0, id1, id2; a hint only */

char *qenc_workspace(char *parent);   /* private directory */
char *qenc_make_dirs(char *path);

char *qenc_generate(uint64_t task, char *parent); /* new key directory */
char *qenc_encrypt(uint64_t task, char *source, char *target, char *public_key);
char *qenc_decrypt(uint64_t task, char *source, char *target, char *keyA, char *keyB, char *keyC);
char *qenc_publish(uint64_t task, char *source, char *target);

#ifdef __cplusplus
}
#endif

#endif
