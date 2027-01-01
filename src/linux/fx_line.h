// The line integral of line_taps.h, a whole scanline at a time.
#include "line_taps.h"
typedef struct {
  Plane src;
  Pixel *dst;
  bool clamp;
  int count;
  LineTap taps[LineTaps];
} Line;
static void sweep(void *context,unsigned y) {
  const Line *u=context;
  int width=u->src.w;
  if (width<=0) return;
  Pixel *restrict row=u->dst+y*width;
  memset(row,0,width*sizeof(Pixel));
  // Add a whole scanline at a time. Handle clamping only at the rim.
  for (int i=0;i<u->count;++i) {
    LineTap t=u->taps[i];
    int sy=(int)y+t.y;
    if (!u->clamp && (unsigned)sy>=(unsigned)u->src.h) continue;
    const Pixel *restrict src=u->src.v+bound(sy,u->src.h)*width;
    int lo=bound(-t.x,width+1), hi=bound(width-t.x,width+1);
    if (u->clamp) {
      Pixel left=t.weight*src[0], right=t.weight*src[width-1];
      for (int j=0;j<lo;++j)
        row[j]+=left;
      for (int j=hi;j<width;++j)
        row[j]+=right;
    }
    for (int j=lo;j<hi;++j)
      row[j]+=t.weight*src[j+t.x];
  }
}
static bool directional(Plane a,Pixel *tmp,const float *p) {
  Line u={.src=a,.dst=tmp,.clamp=!p[4]};
  u.count=line_taps(p,u.taps);
  if (!u.count) return true;
  bs_rows(a.h,sweep,&u);
  memcpy(a.v,tmp,a.w*a.h*sizeof(Pixel));
  return true;
}
