#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>

#define NUMBERS 512
#define SUMS 10
#define ROUNDS 240000
#define CHUNK (8 << 20)
#define MIXER 0x9e3779b97f4a7c15u
#define TICK 2

typedef double vector __attribute__((vector_size(32)));

struct worker {
    pthread_t thread;
    int core;
    uint64_t *memory;
    size_t length;
    uint64_t first;
    atomic_ulong blocks, wrong, broken;
};

static vector numbers[NUMBERS] __attribute__((aligned(64)));
static uint64_t expected;
static pthread_barrier_t ready, agreed;
static uint64_t (*calculate)(void);

#define CALCULATION                                                                    \
    vector sums[SUMS] = {0}, keep = {0.99999904632568359, 0.99999904632568359,         \
                                     0.99999904632568359, 0.99999904632568359};        \
    uint64_t mixed = MIXER;                                                            \
    for (int round = 0; round < ROUNDS; round++) {                                     \
        for (int at = 0; at + SUMS <= NUMBERS; at += SUMS) {                           \
            _Pragma("GCC unroll 10") for (int i = 0; i < SUMS; i++) {                  \
                sums[i] = sums[i] * keep + numbers[at + i];                            \
            }                                                                          \
            mixed = (mixed ^ (mixed >> 29)) * MIXER + at;                              \
        }                                                                              \
    }                                                                                  \
    uint64_t bits[SUMS * 4];                                                           \
    memcpy(bits, sums, sizeof(bits));                                                  \
    for (int i = 0; i < SUMS * 4; i++) {                                               \
        mixed = (mixed ^ bits[i]) * MIXER;                                             \
    }                                                                                  \
    return mixed;

__attribute__((target("avx2,fma"), optimize("fp-contract=fast"))) static uint64_t calculate_wide(void)
{
    CALCULATION
}

static uint64_t calculate_plain(void)
{
    CALCULATION
}

static double seconds(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec + now.tv_nsec / 1e9;
}

static uint64_t pattern(size_t place, uint64_t pass)
{
    uint64_t value = (place + pass * 0x100000001b3u) * MIXER;
    return pass & 1 ? ~value : value;
}

static void write_chunk(struct worker *worker, size_t from, size_t to, uint64_t pass)
{
    for (size_t i = from; i < to; i++) {
        worker->memory[i] = pattern(i, pass);
    }
}

static void check_chunk(struct worker *worker, size_t from, size_t to, uint64_t pass)
{
    size_t broken = 0;
    for (size_t i = from; i < to; i++) {
        broken += worker->memory[i] != pattern(i, pass);
    }
    atomic_fetch_add(&worker->broken, broken);
}

static void *work(void *argument)
{
    struct worker *worker = argument;
    const size_t step = CHUNK / sizeof(uint64_t);
    cpu_set_t cores;
    CPU_ZERO(&cores);
    CPU_SET(worker->core, &cores);
    pthread_setaffinity_np(pthread_self(), sizeof(cores), &cores);
    worker->first = calculate();
    pthread_barrier_wait(&ready);
    pthread_barrier_wait(&agreed);
    for (uint64_t pass = 0;; pass++) {
        for (size_t from = 0; from == 0 || from < worker->length; from += step) {
            size_t to = from + step < worker->length ? from + step : worker->length;
            if (calculate() != expected) {
                atomic_fetch_add(&worker->wrong, 1);
            }
            atomic_fetch_add(&worker->blocks, 1);
            if (pass) {
                check_chunk(worker, from, to, pass - 1);
            }
            write_chunk(worker, from, to, pass);
        }
    }
    return NULL;
}

static uint64_t most_frequent(const struct worker *workers, int count)
{
    uint64_t best = 0;
    int most = 0;
    for (int i = 0; i < count; i++) {
        int same = 0;
        for (int j = 0; j < count; j++) {
            same += workers[j].first == workers[i].first;
        }
        if (same > most) {
            most = same;
            best = workers[i].first;
        }
    }
    return best;
}

static void fill_numbers(void)
{
    uint64_t state = MIXER;
    double *all = (double *)numbers;
    for (int i = 0; i < NUMBERS * 4; i++) {
        state = (state ^ (state >> 31)) * MIXER + 1;
        all[i] = (double)(int64_t)state / 9.3e18;
    }
}

static int prepare(struct worker *workers, size_t bytes)
{
    cpu_set_t cores;
    int count = 0;
    sched_getaffinity(0, sizeof(cores), &cores);
    int all = CPU_COUNT(&cores);
    size_t length = bytes / all / sizeof(uint64_t);
    uint64_t *memory = length ? mmap(NULL, length * all * sizeof(uint64_t), PROT_READ | PROT_WRITE,
                                     MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0)
                              : NULL;
    if (memory == MAP_FAILED) {
        memory = NULL;
        length = 0;
    }
    for (int core = 0; core < CPU_SETSIZE && count < all; core++) {
        if (CPU_ISSET(core, &cores)) {
            workers[count] = (struct worker){.core = core, .memory = memory + length * count, .length = length};
            count++;
        }
    }
    return count;
}

int main(int count, char **arguments)
{
    static struct worker workers[CPU_SETSIZE];
    if (count != 3) {
        fprintf(stderr, "rescue-load SECONDS MEGABYTES   loads all cores and the memory, and tells what went wrong\n");
        return 1;
    }
    double length = atof(arguments[1]);
    prctl(PR_SET_PDEATHSIG, SIGTERM);
    if (nice(10) == -1) {
        perror("nice");
    }
    fill_numbers();
    calculate = __builtin_cpu_supports("avx2") && __builtin_cpu_supports("fma") ? calculate_wide : calculate_plain;
    uint64_t bytes = (uint64_t)atol(arguments[2]) << 20;
    int cores = prepare(workers, bytes < PTRDIFF_MAX ? bytes : PTRDIFF_MAX);
    pthread_barrier_init(&ready, NULL, cores + 1);
    pthread_barrier_init(&agreed, NULL, cores + 1);
    for (int i = 0; i < cores; i++) {
        if (pthread_create(&workers[i].thread, NULL, work, &workers[i])) {
            fprintf(stderr, "A core cannot be loaded.\n");
            return 1;
        }
    }
    pthread_barrier_wait(&ready);
    expected = most_frequent(workers, cores);
    for (int i = 0; i < cores; i++) {
        workers[i].wrong = workers[i].first != expected;
    }
    double began = seconds(), before = began;
    unsigned long blocks_before = 0;
    pthread_barrier_wait(&agreed);
    while (before - began < length) {
        sleep(TICK);
        unsigned long blocks = 0, broken = 0;
        double now = seconds();
        for (int i = 0; i < cores; i++) {
            blocks += workers[i].blocks;
            broken += workers[i].broken;
            if (workers[i].wrong) {
                printf("wrong\t%d\t%lu\n", workers[i].core, workers[i].wrong);
            }
        }
        if (broken) {
            printf("broken\t%lu\n", broken);
        }
        printf("tick\t%.0f\t%.0f\n", now - began, (blocks - blocks_before) * 1000 / (now - before));
        fflush(stdout);
        blocks_before = blocks;
        before = now;
    }
    return 0;
}
