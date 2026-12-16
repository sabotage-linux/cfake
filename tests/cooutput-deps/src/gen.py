import sys
open(sys.argv[1],'w').write('#include "gen.h"\nint genfn(void){return GEN_OK;}\n')
open(sys.argv[2],'w').write('#define GEN_OK 42\n')
