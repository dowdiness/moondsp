"""RBJ denominator in dsp/filter.mbt, rounded only on storage. No dependencies."""
from math import cos, sin, tau
from struct import pack, unpack


def f32(x):
    return unpack('!f', pack('!f', x))[0]


print('hz,Q,bits,D(+1),D(-1),1-a2')
for hz, q in [(1000, 0.707), (1, 10), (23999, 10), (1000, 1e7)]:
    w = tau * hz / 48000
    alpha = sin(w) / (2*q)
    inv = 1 / (1 + alpha)
    for bits, store in [(64, float), (32, f32)]:
        a1, a2 = store(-2*cos(w)*inv), store((1-alpha)*inv)
        print(hz, q, bits, 1+a1+a2, 1-a1+a2, 1-a2, sep=',')
