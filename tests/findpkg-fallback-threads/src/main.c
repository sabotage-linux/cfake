#include <pthread.h>
static void *fn(void *p) { return p; }
int main(void) { pthread_t th; return pthread_create(&th, 0, fn, 0) != 0; }
