#include <stdio.h>
int main(void){ FILE *f=fopen("out.txt","r"); if(!f) return 1; char b[64]; if(!fgets(b,sizeof b,f)) return 2; fclose(f); return !(b[0]=='h'&&b[6]=='c'); }
