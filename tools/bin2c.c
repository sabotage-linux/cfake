#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
/* bin2c: host tool that embeds a file as a C char array.
   Usage: bin2c <input> <output.c> <symbol>
   The output defines: const unsigned char <symbol>[] = {...};
                       const unsigned int <symbol>_len = N; */
int main(int argc, char **argv) {
  if (argc != 4) { fprintf(stderr, "usage: bin2c <input> <output.c> <symbol>\n"); return 1; }
  FILE *in = fopen(argv[1], "rb");
  if (!in) { perror(argv[1]); return 1; }
  FILE *out = fopen(argv[2], "w");
  if (!out) { perror(argv[2]); return 1; }
  fprintf(out, "const unsigned char %s[] = {\n", argv[3]);
  size_t total = 0;
  int c, col = 0;
  while ((c = fgetc(in)) != EOF) {
    if (col == 0) fputc('\t', out);
    fprintf(out, "%d,", c);
    total++;
    if (++col >= 20) { fputc('\n', out); col = 0; }
  }
  if (col) fputc('\n', out);
  fprintf(out, "};\nconst unsigned int %s_len = %zu;\n", argv[3], total);
  fclose(in);
  if (fclose(out) != 0) { perror(argv[2]); return 1; }
  return 0;
}
