enum kind { KIND_SQUARE, KIND_TRIANGLE };
typedef struct shape { int side; enum kind kind; } shape;
int corners(enum kind kind);
