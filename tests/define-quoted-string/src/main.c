#include <string.h>
int main(void){ const char *v = WEECHAT_VERSION; const char *l = WEECHAT_LICENSE; return (strcmp(v,"4.7.1")||strcmp(l,"GPL3"))?1:0; }
