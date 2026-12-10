#include <string.h>
#ifndef BUILD_TIMESTAMP
#error no timestamp
#endif
int main(void){return strstr(BUILD_TIMESTAMP, "-")?0:1;}
