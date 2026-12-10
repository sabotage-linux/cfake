#include "fake.h"
int libf(void); int main(void){return libf()==7 && fakef()==7 ? 0 : 1;}
