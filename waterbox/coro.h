/* coro.h - the engine's main loop as a coroutine (coro.c) */
#ifndef XT_CORO_H
#define XT_CORO_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct coro coro;

/* a coroutine that will run fn on a stack of stack_size bytes; not started */
coro *coro_create(void (*fn)(void), size_t stack_size);
/* runs it until it yields or finishes */
void coro_resume(coro *c);
/* from inside it: back to whoever resumed it */
void coro_yield(coro *c);
void coro_destroy(coro *c);

#ifdef __cplusplus
}
#endif

#endif
