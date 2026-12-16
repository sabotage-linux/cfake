#include <stdio.h>
int main(void){
#ifdef NDEBUG
  puts("NDEBUG");
#else
  puts("ASSERT_ON");
#endif
  return 0;
}
