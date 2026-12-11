typedef void (*dtor_func)(void *);
int TEST_FUNC(dtor_func func, void *obj, void *dso);
int main(void){return TEST_FUNC(0,0,0) ? 0 : 1;}
