#include <HsFFI.h>
#include <Adder_stub.h>
#include <adder.h>

void adder_start(void) { hs_init(0, 0); }
void adder_stop(void) { hs_exit(); }
int adder_sum(int x, int y) { return adderAdd(x, y); }
