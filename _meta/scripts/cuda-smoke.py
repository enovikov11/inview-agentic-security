#!/usr/bin/env python3
"""Real CUDA compute smoke test, stdlib only (ctypes -> CUDA driver API).

JIT-compiles a tiny PTX kernel (saxpy: y = a*x + y), runs it on GPU 0 and
checks every element against the expected value. Exit code 0 only if the
GPU actually computed the right answer. No CUDA toolkit needed: the driver
(libcuda) contains the PTX JIT compiler.
"""
import array
import ctypes
import os
import sys
import time

LIBCUDA = os.environ.get("LAB_LIBCUDA", "/usr/local/nvidia/lib64/libcuda.so.1")
N = 1 << 20          # 1M floats
A = 2.0

# PTX ISA 8.0, virtual arch sm_75: the driver JITs it for the real GPU (sm_120 here).
PTX = b"""
.version 8.0
.target sm_75
.address_size 64

.visible .entry saxpy(.param .u64 p_x, .param .u64 p_y, .param .f32 p_a, .param .u32 p_n)
{
    .reg .pred  %p<2>;
    .reg .b32   %r<6>;
    .reg .f32   %f<4>;
    .reg .b64   %rd<8>;

    ld.param.u64    %rd1, [p_x];
    ld.param.u64    %rd2, [p_y];
    ld.param.f32    %f1, [p_a];
    ld.param.u32    %r1, [p_n];
    mov.u32         %r2, %ctaid.x;
    mov.u32         %r3, %ntid.x;
    mov.u32         %r4, %tid.x;
    mad.lo.s32      %r5, %r2, %r3, %r4;
    setp.ge.u32     %p1, %r5, %r1;
    @%p1 bra        DONE;
    cvta.to.global.u64 %rd3, %rd1;
    cvta.to.global.u64 %rd4, %rd2;
    mul.wide.u32    %rd5, %r5, 4;
    add.s64         %rd6, %rd3, %rd5;
    add.s64         %rd7, %rd4, %rd5;
    ld.global.f32   %f2, [%rd6];
    ld.global.f32   %f3, [%rd7];
    fma.rn.f32      %f3, %f1, %f2, %f3;
    st.global.f32   [%rd7], %f3;
DONE:
    ret;
}
"""

cuda = ctypes.CDLL(LIBCUDA)


def check(name, rc):
    if rc != 0:
        msg = ctypes.c_char_p()
        cuda.cuGetErrorString(rc, ctypes.byref(msg))
        sys.exit(f"FAIL: {name} -> {rc} ({msg.value.decode() if msg.value else '?'})")


def main():
    check("cuInit", cuda.cuInit(0))
    ver, count = ctypes.c_int(), ctypes.c_int()
    check("cuDriverGetVersion", cuda.cuDriverGetVersion(ctypes.byref(ver)))
    check("cuDeviceGetCount", cuda.cuDeviceGetCount(ctypes.byref(count)))
    if count.value < 1:
        sys.exit("FAIL: no CUDA devices")
    dev = ctypes.c_int()
    check("cuDeviceGet", cuda.cuDeviceGet(ctypes.byref(dev), 0))
    name = ctypes.create_string_buffer(256)
    check("cuDeviceGetName", cuda.cuDeviceGetName(name, 256, dev))
    major, minor = ctypes.c_int(), ctypes.c_int()
    check("attr major", cuda.cuDeviceGetAttribute(ctypes.byref(major), 75, dev))  # COMPUTE_CAPABILITY_MAJOR
    check("attr minor", cuda.cuDeviceGetAttribute(ctypes.byref(minor), 76, dev))  # COMPUTE_CAPABILITY_MINOR
    mem = ctypes.c_size_t()
    check("cuDeviceTotalMem", cuda.cuDeviceTotalMem_v2(ctypes.byref(mem), dev))
    print(f"device 0: {name.value.decode()}  sm_{major.value}{minor.value}  "
          f"{mem.value / 2**30:.1f} GiB  driver API {ver.value // 1000}.{ver.value % 1000 // 10}")

    ctx = ctypes.c_void_p()
    check("cuDevicePrimaryCtxRetain", cuda.cuDevicePrimaryCtxRetain(ctypes.byref(ctx), dev))
    check("cuCtxSetCurrent", cuda.cuCtxSetCurrent(ctx))

    # JIT the PTX; capture the JIT error log for diagnostics.
    log = ctypes.create_string_buffer(8192)
    opts = (ctypes.c_int * 2)(5, 6)  # CU_JIT_ERROR_LOG_BUFFER, CU_JIT_ERROR_LOG_BUFFER_SIZE_BYTES
    vals = (ctypes.c_void_p * 2)(ctypes.cast(log, ctypes.c_void_p), ctypes.c_void_p(8192))
    module, fn = ctypes.c_void_p(), ctypes.c_void_p()
    t0 = time.perf_counter()
    rc = cuda.cuModuleLoadDataEx(ctypes.byref(module), ctypes.create_string_buffer(PTX), 2, opts, vals)
    if rc != 0:
        print("JIT log:", log.value.decode(errors="replace"), file=sys.stderr)
    check("cuModuleLoadDataEx (PTX JIT)", rc)
    jit_ms = (time.perf_counter() - t0) * 1000
    check("cuModuleGetFunction", cuda.cuModuleGetFunction(ctypes.byref(fn), module, b"saxpy"))

    x = array.array("f", (i * 0.5 for i in range(N)))
    y = array.array("f", [1.0]) * N
    nbytes = N * 4
    dx, dy = ctypes.c_uint64(), ctypes.c_uint64()
    check("cuMemAlloc x", cuda.cuMemAlloc_v2(ctypes.byref(dx), ctypes.c_size_t(nbytes)))
    check("cuMemAlloc y", cuda.cuMemAlloc_v2(ctypes.byref(dy), ctypes.c_size_t(nbytes)))
    check("HtoD x", cuda.cuMemcpyHtoD_v2(dx, ctypes.c_void_p(x.buffer_info()[0]), ctypes.c_size_t(nbytes)))
    check("HtoD y", cuda.cuMemcpyHtoD_v2(dy, ctypes.c_void_p(y.buffer_info()[0]), ctypes.c_size_t(nbytes)))

    a, n = ctypes.c_float(A), ctypes.c_uint32(N)
    params = (ctypes.c_void_p * 4)(*(ctypes.addressof(v) for v in (dx, dy, a, n)))
    block = 256
    grid = (N + block - 1) // block
    t0 = time.perf_counter()
    check("cuLaunchKernel", cuda.cuLaunchKernel(fn, grid, 1, 1, block, 1, 1, 0, None, params, None))
    check("cuCtxSynchronize", cuda.cuCtxSynchronize())
    run_ms = (time.perf_counter() - t0) * 1000

    out = array.array("f", bytes(nbytes))
    check("DtoH y", cuda.cuMemcpyDtoH_v2(ctypes.c_void_p(out.buffer_info()[0]), dy, ctypes.c_size_t(nbytes)))
    # Values are exactly representable in float32 -> exact comparison is valid.
    bad = [i for i in range(N) if out[i] != A * (i * 0.5) + 1.0]
    cuda.cuMemFree_v2(dx)
    cuda.cuMemFree_v2(dy)
    cuda.cuModuleUnload(module)
    cuda.cuDevicePrimaryCtxRelease(dev)
    if bad:
        i = bad[0]
        sys.exit(f"FAIL: {len(bad)}/{N} wrong elements, first y[{i}]={out[i]} expected {A * i * 0.5 + 1.0}")
    print(f"saxpy on {N} floats: all correct (y[{N - 1}]={out[N - 1]:.1f}); "
          f"PTX JIT {jit_ms:.1f} ms, kernel+sync {run_ms:.2f} ms")
    print("PASS: real CUDA compute")


if __name__ == "__main__":
    main()
