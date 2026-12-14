/* A short-lived thread exits first, THEN two threads deadlock (AB-BA).
   DMAAUS should still report the deadlock. */
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>

pthread_mutex_t lock_a = PTHREAD_MUTEX_INITIALIZER;
pthread_mutex_t lock_b = PTHREAD_MUTEX_INITIALIZER;

void *quick(void *arg) { return NULL; }

void *thread1(void *arg) {
    pthread_mutex_lock(&lock_a);
    sleep(1);
    pthread_mutex_lock(&lock_b);
    return NULL;
}

void *thread2(void *arg) {
    pthread_mutex_lock(&lock_b);
    sleep(1);
    pthread_mutex_lock(&lock_a);
    return NULL;
}

int main(void) {
    pthread_t q, a, b;
    pthread_create(&q, NULL, quick, NULL);
    pthread_join(q, NULL);                 /* one thread has now exited */
    puts("dyn_exitlock: first thread gone, deadlocking now");
    fflush(stdout);
    pthread_create(&a, NULL, thread1, NULL);
    pthread_create(&b, NULL, thread2, NULL);
    pthread_join(a, NULL);                 /* never returns */
    pthread_join(b, NULL);
    return 0;
}
