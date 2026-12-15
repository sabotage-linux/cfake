#include <stdio.h>
int main(int argc, char **argv){ FILE *f=fopen(argv[1],"w"); if(!f) return 1; fputs("int tbl(void){return 7;}\n",f); fclose(f); return 0; }
