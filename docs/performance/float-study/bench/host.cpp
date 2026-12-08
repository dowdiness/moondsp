// C++17 host arithmetic model, not an implementation of the MoonBit engine.
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <iomanip>
#include <iostream>
#include <string>
#include <type_traits>
#include <vector>

#ifdef __FAST_MATH__
#error build without fast-math
#endif
constexpr long double tau = 6.283185307179586476925286766559005768L;
enum Kind { osc, filter, env, delayline, pm, fm, poly };
const char* names[] = {"osc", "filter", "env", "delay", "pm", "fm", "poly8"};
template<class S, class A, bool Fixed> struct Model {
  using Sample = S;
  using Acc = A;
  using Phase = std::conditional_t<Fixed,uint32_t,A>;
  static Phase step(A cycles) {
    if constexpr (Fixed) return uint32_t(cycles * A(4294967296.) + A(.5));
    else return cycles;
  }
  static A cycles(Phase p) {
    if constexpr (Fixed) return A(p) / A(4294967296.);
    else return p;
  }
  static void advance(Phase& p, Phase inc) {
    p += inc;  // uint32_t overflow is the wrap in Q0.32.
    if constexpr (!Fixed) if (p >= 1) p -= 1;
  }
};
using Ref = Model<long double,long double,false>;

template<Kind K, class M> struct Kernel {
  using S = typename M::Sample; using A = typename M::Acc; using P = typename M::Phase;
  static constexpr int voices = K == poly ? 8 : 1;
  // A single fixture layout across kernels. delay storage only for kernels using it.
  std::array<P,voices> phase{}, inc{};
  P mod{}, modInc;
  std::array<A,voices> z{}, level{};
  A alpha, rise, fall, base;
  std::array<S,4096> input;
  std::vector<S> ring;
  uint32_t t = 0;
  Kernel(int sr, int seed):ring(K == delayline || K == poly ? 2048 : 0) {
    base = A(220 + seed % 37) / A(sr);
    modInc=M::step(A(7.31)/sr);
    alpha=-std::expm1(-A(tau)*A(1600)/sr);
    rise=-std::expm1(-A(1)/(A(.012)*sr)); fall=-std::expm1(-A(1)/(A(.18)*sr));
    for(int v=0;v<voices;v++) inc[v]=M::step(base*(A(1)+A(v)*A(.071)));
    uint32_t x=seed;
    for(auto& y:input) { x=1664525u*x+1013904223u; y=S(int(x>>16)-32768)/S(32768); }
  }
  S tick() {
    S y=0;
    if constexpr (K==osc || K==poly || K==fm || K==pm) {
      A modulation=0;
      if constexpr(K==pm || K==fm) {
        modulation=std::sin(A(tau)*M::cycles(mod)); M::advance(mod,modInc);
      }
      for(int v=0; v<voices; v++) {
        A p=M::cycles(phase[v]);
        if constexpr(K==pm) p+=A(.37)*modulation;
        S wave=S(std::sin(A(tau)*p));
        if constexpr(K==fm) M::advance(phase[v],M::step(base*(1+A(.7)*modulation)));
        else M::advance(phase[v],inc[v]);
        if constexpr(K==poly) {
          bool gate=((t+v*773)&8191)<4600;
          level[v]+=(A(gate)-level[v])*(gate?rise:fall);
          z[v]+=(A(wave)-z[v])*alpha;
          y+=S(z[v])*S(level[v])/S(voices);
        } else y=wave;
      }
    } else if constexpr(K==filter) { z[0]+=(A(input[t&4095])-z[0])*alpha; y=S(z[0]); }
    else if constexpr(K==env) { bool g=(t&8191)<4600; level[0]+=(A(g)-level[0])*(g?rise:fall); y=S(level[0]); }
    else y=input[t&4095];
    if constexpr(K==delayline || K==poly) {
      S a=ring[(t-911)&2047], b=ring[(t-912)&2047];
      S wet=a+(b-a)*S(.375);
      ring[t&2047]=y+wet*S(.63); y=y*S(.7)+wet*S(.3);
    }
    ++t; return y;
  }
};

template<class M,Kind K> void run(bool timed,int sr,int block,int frames,int seed) {
  using S=typename M::Sample;
  Kernel<K,M> k(sr,seed);
  std::vector<S> out(block);
  if(timed) {
    auto render=[&]{
      for(auto& x:out) x=k.tick();
      // GNU compiler barrier: all block outputs escape; no extra per-sample checksum.
      asm volatile("" : : "r"(out.data()) : "memory");
    };
    for(int i=0;i<8192;i+=block) render();
    auto start=std::chrono::steady_clock::now();
    for(int i=0;i<frames;i+=block) render();
    auto end=std::chrono::steady_clock::now();
    double check=0; for(auto x:out) check+=double(x);
    std::cout << std::chrono::duration<double,std::nano>(end-start).count()/frames << ' ' << check << ' '
      << sizeof(k)+k.ring.capacity()*sizeof(S)+out.capacity()*sizeof(S) << '\n';
  } else {
    Kernel<K,Ref> r(sr,seed); long double sum=0,peak=0,signal=0;
    for(int i=0;i<frames;i++) {
      long double a=k.tick(), b;
      if constexpr (K==osc || K==pm || K==fm) {
        const long double carrier=(220+seed%37)/(long double)sr, w=tau*7.31L/sr;
        long double p=i*carrier;
        if constexpr(K==pm) p+=.37L*std::sin(i*w);
        if constexpr(K==fm) p+=carrier*.7L*std::sin(i*w/2)*std::sin((i-1)*w/2)/std::sin(w/2);
        b=std::sin(tau*p);
      } else b=r.tick();
      long double d=a-b;
      peak=std::max(peak,std::abs(d)); sum+=d*d; signal+=b*b;
    }
    std::cout << std::sqrt(sum/frames) << ' ' << peak << ' ' << std::sqrt(signal/frames) << '\n';
  }
}

template<class M> void edge(int sr,int n) {
  using A=typename M::Acc; using S=typename M::Sample;
  // At half-scale these tiny increments can vanish before reaching the output.
  auto p=M::step(A(.5)); auto step=M::step(A(.001L)/sr);
  A z=A(.5), alpha=-std::expm1(-A(tau)*A(.0002L)/sr);
  A e=A(.5), release=-std::expm1(-A(1)/(A(1000)*sr));
  for(int i=0;i<n;i++) { M::advance(p,step); z+=(1-z)*alpha; e+=(0-e)*release; }
  std::cout << M::cycles(p) << ' ' << S(z) << ' ' << S(e) << ' '
    << .5L+n*.001L/sr << ' ' << 1-.5L*std::exp(-tau*.0002L*n/sr) << ' '
    << .5L*std::exp(-1.L*n/(1000.L*sr)) << '\n';
}
template<class M> void dispatch(std::string job,int k,int sr,int b,int n,int seed) {
  if(job=="edge") { edge<M>(sr,n); return; }
  using F=void(*)(bool,int,int,int,int);
  const F f[]={run<M,osc>,run<M,filter>,run<M,env>,run<M,delayline>,run<M,pm>,run<M,fm>,run<M,poly>};
  f[k](job=="time",sr,b,n,seed);
}
int main(int argc,char** argv) {
  if(argc!=8) return 1;
  std::string job=argv[1], m=argv[2]; int k=0;
  while(k<7 && names[k]!=std::string(argv[3])) ++k;
  int sr=std::atoi(argv[4]),b=std::atoi(argv[5]),n=std::atoi(argv[6]),seed=std::atoi(argv[7]);
  if(k==7 || sr<8000 || b<=0 || n<=0 || n%b || (job!="edge" && job!="time" && job!="error")) return 2;
  std::cout << std::setprecision(17);
  if(m=="f64") dispatch<Model<double,double,false>>(job,k,sr,b,n,seed);
  else if(m=="f32") dispatch<Model<float,float,false>>(job,k,sr,b,n,seed);
  else if(m=="mixed") dispatch<Model<float,double,false>>(job,k,sr,b,n,seed);
  else if(m=="q32") dispatch<Model<float,float,true>>(job,k,sr,b,n,seed);
  else return 3;
}
