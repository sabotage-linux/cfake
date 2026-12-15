#include <stdio.h>
int main(int argc, char **argv){ FILE *f=fopen(argv[1],"w"); if(!f) return 1; fputs("int tok(void){return 5;}\n",f); fclose(f); return 0; }
