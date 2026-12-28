#include "shape.h"

int corners(enum kind kind) { return kind == KIND_SQUARE ? 4 : 3; }
