// Exact exposure integral of the bilinear interpolant along a line. Sort
// the crossings of pixel centres once. Inside each cell, the tent-product
// weight is quadratic: its mean is midpoint + mixed term * (span^2/12).
// Shared by the CPU reference (fx_line.h) and the wgpu canvas (soft.h).
#pragma once
#include <math.h>
#include <stdlib.h>
enum { LineTaps = 928 };
typedef struct {
  int x,y;
  float weight;
} LineTap;
static int by_time(const void *left,const void *right) {
  double a=*(const double *)left,b=*(const double *)right;
  return (a>b)-(a<b);
}
static void deposit(LineTap *taps,int *count,int x,int y,double value) {
  if (value<=0) return;
  for (int i=*count-1;i>=0;--i) {
    LineTap *t=&taps[i];
    if (x==t->x && y==t->y) {
      t->weight+=(float)value;
      return;
    }
  }
  taps[(*count)++]=(LineTap){x,y,(float)value};
}
// The taps of a directional_blur record; none when it is off.
static int line_taps(const float *p,LineTap *taps) {
  double length=fmin(160,p[1]);
  if (length<=0) return 0;
  double angle=remainder(p[2],360),bias=fmin(1,fmax(-1,p[3]));
  if (angle>=90) {angle-=180; bias=-bias;}
  else if (angle < -90) {angle+=180; bias=-bias;}
  double dx=angle==-90 ? 0 : cos(angle*(3.14159265358979323846/180)),dy=sin(angle*(3.14159265358979323846/180));
  double begin=-.5*length*(1+bias),end=.5*length*(1-bias);
  // At most length*(abs(dx)+abs(dy)) + 2 interior events. No more
  // than 231 spans and four possibly new weights per span.
  double time[232]={begin,end};
  int n=2,count=0;
  for (int k=0;k<2;++k) {
    double slope=k ? dy : dx;
    if (!slope) continue;
    for (int i=-160;i<=160;++i) {
      double t=i/slope;
      if (t>begin && t<end) time[n++]=t;
    }
  }
  qsort(time,n,sizeof(double),by_time);
  for (int i=1;i<n;++i) {
    double dt=time[i]-time[i-1], mid=.5*(time[i]+time[i-1]);
    double px=dx*mid,py=dy*mid;
    int x=floor(px),y=floor(py);
    double f=px-x,g=py-y,k=dx*dy*dt*dt/12,m=dt/length;
    deposit(taps,&count,x,  y,  m*((1-f)*(1-g)+k));
    deposit(taps,&count,x+1,y,  m*(   f *(1-g)-k));
    deposit(taps,&count,x,  y+1,m*((1-f)*   g -k));
    deposit(taps,&count,x+1,y+1,m*(   f *   g +k));
  }
  return count;
}
