extern int foofn(void); extern int barfn(void); int main(){return foofn()==1 && barfn()==2 ? 0 : 1;}
