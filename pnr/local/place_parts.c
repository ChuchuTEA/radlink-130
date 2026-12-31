// Global placer with one box for each part of the chip, by simulated annealing. v5.3: any number of boxes, each with its own density.
// It minimizes wire length (half perimeter) with a limit of occupation per bin. OpenROAD makes the result legal afterwards.
// Usage: place_parts input.txt output.txt [millions of moves] [seed]
// MIDDLE, in the environment: 0.2 lets the middle of a tall box have 0.8 times its occupation, and its ends 1.2 times. The wires crowd in the middle.
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { float x0, y0, x1, y1, u; } Box;                    // u: the occupation that is allowed inside
static uint64_t s = 88172645463325252ull;
static inline uint32_t rnd(void) { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return (uint32_t)(s >> 32); }
static inline float uf(void) { return rnd() * (1.0f / 4294967296.0f); }

static int N, M, P, K;                    // cells, nets, pins, boxes
static float *w, *X, *Y; static int *grp;    // grp: the box of each cell, or -1: anywhere outside the boxes
static int *ns, *np_c; static float *np_x, *np_y;   // pins of each net
static int *cs, *cn;                      // nets of each cell
static float *nl; static Box core, box[64];
static int BX, BY; static float bw, bh, *use_, *cap; static float lam;

static float netlen(int n) {
    float a = 1e9, b = -1e9, c = 1e9, d = -1e9;
    for (int k = ns[n]; k < ns[n + 1]; k++) {
        int i = np_c[k]; float x = i < 0 ? np_x[k] : X[i], y = i < 0 ? np_y[k] : Y[i];
        if (x < a) a = x; if (x > b) b = x; if (y < c) c = y; if (y > d) d = y;
    }
    return (b - a) + (d - c);
}
static inline int bin(float x, float y) {
    int i = (int)((x - core.x0) / bw), j = (int)((y - core.y0) / bh);
    if (i < 0) i = 0; if (i >= BX) i = BX - 1; if (j < 0) j = 0; if (j >= BY) j = BY - 1;
    return j * BX + i;
}
static inline float over(int b, float u) { float o = u - cap[b]; return o > 0 ? o * (4.0f + o) * lam / cap[b] : 0; }
static int inside(Box b, float x, float y) { return x >= b.x0 && x <= b.x1 && y >= b.y0 && y <= b.y1; }
static int legal(int i, float x, float y) {
    if (grp[i] >= 0) { Box b = box[grp[i]]; b.x1 -= w[i]; b.y1 -= 2.72f; return inside(b, x, y); }   // the whole cell, not only its corner
    if (!inside(core, x, y)) return 0;
    for (int k = 0; k < K; k++) if (inside(box[k], x, y)) return 0;
    return 1;
}
static float shared(float a0, float a1, float b0, float b1) { float d = fminf(a1, b1) - fmaxf(a0, b0); return d > 0 ? d : 0; }

int main(int argc, char **argv) {
    FILE *f = fopen(argv[1], "r"); double mv = argc > 3 ? atof(argv[3]) : 150; if (argc > 4) s += 7919ull * atoi(argv[4]);
    float util;
    if (fscanf(f, "%d %d %d %d %f", &N, &M, &P, &K, &util) != 5 || K > 64) return 1;
    if (fscanf(f, "%f %f %f %f", &core.x0, &core.y0, &core.x1, &core.y1) != 4) return 1;
    for (int k = 0; k < K; k++) if (fscanf(f, "%f %f %f %f %f", &box[k].x0, &box[k].y0, &box[k].x1, &box[k].y1, &box[k].u) != 5) return 1;
    w = malloc(N * 4); X = malloc(N * 4); Y = malloc(N * 4); grp = malloc(N * 4);
    for (int i = 0; i < N; i++) if (fscanf(f, "%f %d", &w[i], &grp[i]) != 2) return 1;
    ns = calloc(M + 1, 4); np_c = malloc(P * 4); np_x = malloc(P * 4); np_y = malloc(P * 4); cs = calloc(N + 2, 4);
    for (int n = 0, k = 0; n < M; n++) {
        int c; if (fscanf(f, "%d", &c) != 1) return 1;
        for (int j = 0; j < c; j++, k++) { if (fscanf(f, "%d %f %f", &np_c[k], &np_x[k], &np_y[k]) != 3) return 1; if (np_c[k] >= 0) cs[np_c[k] + 1]++; }
        ns[n + 1] = k;
    }
    for (int i = 0; i < N; i++) cs[i + 1] += cs[i];
    cn = malloc((cs[N] + 1) * 4); int *t = calloc(N, 4);
    for (int n = 0; n < M; n++) for (int k = ns[n]; k < ns[n + 1]; k++) if (np_c[k] >= 0) { int i = np_c[k]; cn[cs[i] + t[i]++] = n; }
    const float H = 2.72f; bw = 9.2f; bh = 3 * H;
    BX = (int)((core.x1 - core.x0) / bw); BY = (int)((core.y1 - core.y0) / bh); bw = (core.x1 - core.x0) / BX; bh = (core.y1 - core.y0) / BY;
    use_ = calloc(BX * BY, 4); cap = malloc(BX * BY * 4); const float middle = getenv("MIDDLE") ? atof(getenv("MIDDLE")) : 0;
    for (int b = 0; b < BX * BY; b++) {                           // each bin admits what its box admits, over the area that is inside
        float x = core.x0 + (b % BX) * bw, y = core.y0 + (b / BX) * bh; int in = 0; cap[b] = 0;
        for (int k = 0; k < K; k++) {
            float s = shared(x, x + bw, box[k].x0, box[k].x1) * shared(y, y + bh, box[k].y0, box[k].y1), tall = box[k].y1 - box[k].y0;
            if (s > 0 && middle && tall > 100) s *= 1 + middle * (4 * fabsf((y + bh / 2 - box[k].y0) / tall - 0.5f) - 1);
            if (s > 0) { cap[b] += box[k].u * s; in = 1; }
        }
        if (!in) cap[b] = util * bw * bh;
        if (cap[b] < 1) cap[b] = 1;
    }
    for (int i = 0; i < N; i++) {
        Box b = grp[i] >= 0 ? box[grp[i]] : core;
        do { X[i] = b.x0 + uf() * (b.x1 - b.x0); Y[i] = b.y0 + uf() * (b.y1 - b.y0); } while (!legal(i, X[i], Y[i]));
        use_[bin(X[i], Y[i])] += w[i] * H;
    }
    nl = malloc(M * 4); double L = 0; for (int n = 0; n < M; n++) L += nl[n] = netlen(n);
    fprintf(stderr, "start: %.1f mm\n", L / 1000);
    double total = mv * 1e6; float T = 400, R = core.x1 - core.x0; const int steps = 200; float nn[4096];
    for (int st = 0; st < steps; st++) {
        long acc = 0, cnt = (long)(total / steps); lam = 1.0f + 40.0f * st * st / (steps * steps);
        for (long m = 0; m < cnt; m++) {
            int i = rnd() % N; float ox = X[i], oy = Y[i];
            float rx = R, ry = R;
            if (grp[i] >= 0) { Box *b = &box[grp[i]]; rx = fminf(R, b->x1 - b->x0); ry = fminf(R, b->y1 - b->y0); }
            float x = ox + (2 * uf() - 1) * rx, y = oy + (2 * uf() - 1) * ry;
            if (!legal(i, x, y)) continue;
            int a = bin(ox, oy), b = bin(x, y); float ar = w[i] * H, d = 0;
            if (a != b) d += over(b, use_[b] + ar) - over(b, use_[b]) + over(a, use_[a] - ar) - over(a, use_[a]);
            X[i] = x; Y[i] = y; int q = 0;
            for (int k = cs[i]; k < cs[i + 1]; k++) { nn[q] = netlen(cn[k]); d += nn[q++] - nl[cn[k]]; }
            if (d <= 0 || uf() < expf(-d / T)) {
                q = 0; for (int k = cs[i]; k < cs[i + 1]; k++) nl[cn[k]] = nn[q++];
                if (a != b) { use_[a] -= ar; use_[b] += ar; }
                acc++;
            } else { X[i] = ox; Y[i] = oy; }
        }
        float r = (float)acc / cnt; T *= r > 0.9f ? 0.5f : r > 0.8f ? 0.85f : r > 0.15f ? 0.96f : 0.9f;
        if (getenv("VERBOSE") && st % 20 == 0) fprintf(stderr, "%d T=%.2f R=%.0f acc=%.2f\n", st, T, R, r);
        R *= 1 - 0.44f + r; if (R > core.x1 - core.x0) R = core.x1 - core.x0; if (R < 6) R = 6;
    }
    L = 0; for (int n = 0; n < M; n++) L += netlen(n);
    float mx = 0; for (int b = 0; b < BX * BY; b++) { float u = use_[b] / cap[b]; if (cap[b] > 5 && u > mx) mx = u; }
    fprintf(stderr, "end: %.1f mm, the fullest bin is at %.2f of its limit\n", L / 1000, mx);
    f = fopen(argv[2], "w"); for (int i = 0; i < N; i++) fprintf(f, "%.3f %.3f\n", X[i], Y[i]); fclose(f);
    return 0;
}
