#include <dlfcn.h>
int main(void){void *h=dlopen("libm.so",0); return h?0:1;}
