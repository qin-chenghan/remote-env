import time
d = {i: i for i in range(1024)}
def f(x):
    return x + 1
N = 3000000
t0 = time.perf_counter(); s = 0
for i in range(N):
    s = f(d[i & 1023])
t1 = time.perf_counter()
print('dict+call ns/iter', round((t1 - t0) / N * 1e9, 1), 'ops/s', round(N / (t1 - t0)))
class C: pass
c = C(); c.a = 1
t0 = time.perf_counter()
for i in range(N):
    s = c.a + c.a
t1 = time.perf_counter()
print('attr ns/iter', round((t1 - t0) / N * 1e9, 1))
t0 = time.perf_counter()
for i in range(N):
    s = i * 2 + 1
t1 = time.perf_counter()
print('int loop ns/iter', round((t1 - t0) / N * 1e9, 1))
