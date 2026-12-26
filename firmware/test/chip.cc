// The chip on a desk, with a program at the other end of its SPI. Yosys translates the Verilog to C++ (CXXRTL), so it is some hundred times faster than a simulator.
// It takes the same orders as chip.v, which does the same with the gates. Time is in picoseconds, and it only moves while an order needs it.
#include "verilog.cc"
#include <vector>

struct Chip {
    cxxrtl_design::p_radlink__soc__v54__top pins;
    long long now = 0, next = 10000, period = 20000, half = 125000, cycle = 0, wrong = -1, bits = 0, answers_wrong = -1, answers = 0, pulses = 0, lost = -1, twice = -1;
    std::vector<long long> symbols;                  // cycle * 4 + c1 * 2 + c2, or -1 for a reset
};

static void until(Chip *c, long long t)
{
    for (; c->next <= t; c->next += c->period / 2) {
        const bool rises = !c->pins.p_clk.get<bool>();
        if (rises && ++c->cycle && c->pins.p_tx__valid.get<bool>())
            c->symbols.push_back(c->cycle * 4 + c->pins.p_tx__c1.get<bool>() * 2 + c->pins.p_tx__c2.get<bool>());
        c->pins.p_clk.set<bool>(rises);
        c->pins.step();
    }
    c->now = t;
}

template <class Pin> static void set(Chip *c, Pin &pin, bool level)
{
    pin.template set<bool>(level);
    c->pins.step();
}

// Two wrong bits in one word of the memory: the code cannot repair it
static void spoil(Chip *c, unsigned word)
{
    auto &a = c->pins.p_u__mem_2e_gen__col_5b_0_5d__2e_u__col_2e_mem, &b = c->pins.p_u__mem_2e_gen__col_5b_5_5d__2e_u__col_2e_mem;
    for (auto *m : {&a, &b})
        m->next.template set<uint32_t>(m->curr.template get<uint32_t>() ^ 1u << (word & 15)), m->curr = m->next;
}

extern "C" {
Chip *chip_new()
{
    Chip *c = new Chip;
    set(c, c->pins.p_spi__cs__n, true);
    return c;
}
void chip_delete(Chip *c) { delete c; }
long chip_symbols(Chip *c, const long long **where) { *where = c->symbols.data(); return (long)c->symbols.size(); }

long chip_order(Chip *c, char op, long n)
{
    auto &p = c->pins;
    long answer = 0;
    switch (op) {
    case 'p': c->period = n; break;
    case 'h': c->half = n; break;                    // half a period of SCK
    case 's': set(c, p.p_spi__cs__n, n); break;
    case 'k': set(c, p.p_spi__sck, n); break;
    case 'm': set(c, p.p_spi__mosi, n); break;
    case 'i': answer = p.p_spi__miso.get<bool>(); break;
    case 'e': set(c, p.p_tx__en, n); break;
    case 'r': set(c, p.p_rst__n, n); if (!n) c->symbols.push_back(-1); break;
    case 'w': until(c, c->now + n * 1000LL); break;  // nanoseconds
    case 't': until(c, c->now + n); break;
    case 'n': answer = (long)c->symbols.size(); break;
    case 'c': answer = (long)c->cycle; break;
    case 'd': answer = p.p_gen__tmr_2e_u__lane__b_2e_u__fifo_2e_rd__ptr.get<uint32_t>(); break; // where the next word comes out of the memory
    case 'f': answer = (long)c->bits; c->wrong = n; c->bits = 0; break;            // the bit that arrives wrong, counted from here
    case 'g': answer = (long)c->answers; c->answers_wrong = n; c->answers = 0; break; // the bit that comes back wrong
    case 'j': answer = (long)c->pulses; c->lost = n; c->pulses = 0; break;          // the pulse of SCK that does not arrive
    case 'y': answer = (long)c->pulses; c->twice = n; c->pulses = 0; break;         // the one that arrives twice
    case 'u': spoil(c, p.p_gen__tmr_2e_u__lane__b_2e_u__fifo_2e_rd__ptr.get<uint32_t>() + n); break; // the word that goes out n places later
    case 'b': answer = p.p_tx__busy.get<bool>(); break;
    case 'x':                                        // a byte
        for (int i = 7; i >= 0; i--) {
            set(c, p.p_spi__mosi, (n >> i & 1) ^ (c->bits++ == c->wrong));
            until(c, c->now + c->half);
            answer = answer << 1 | (p.p_spi__miso.get<bool>() ^ (c->answers++ == c->answers_wrong));
            set(c, p.p_spi__sck, c->pulses != c->lost);
            until(c, c->now + c->half);
            set(c, p.p_spi__sck, false);
            if (c->pulses++ == c->twice) {
                until(c, c->now + 4 * c->period);
                set(c, p.p_spi__sck, true);
                until(c, c->now + 3 * c->period);
                set(c, p.p_spi__sck, false);
            }
        }
    }
    return answer;
}
}
