#include <stdio.h>
#include <string.h>
#include "out.h"
int main(void) {
  printf("%s %s %s %s\n", R1, R2, R3, R4);
  if (strcmp(R1, "yes") || strcmp(R2, "yes") || strcmp(R3, "no") || strcmp(R4, "yes")) return 1;
  return 0;
}
