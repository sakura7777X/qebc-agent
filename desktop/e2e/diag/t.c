#include <stdio.h>
#include "qenc_core.h"
int main(){ char*r=qenc_public_info("public.qpub"); puts(r); qenc_free(r); puts("fine"); return 0;}
