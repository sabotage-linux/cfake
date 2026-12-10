#ifdef _DEBUG
int libfn(void){return 2;}
#elif defined(_RELEASE)
int libfn(void){return 3;}
#else
int libfn(void){return 1;}
#endif
