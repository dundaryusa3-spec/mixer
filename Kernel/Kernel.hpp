#pragma once
#include "Studio.h"
#include <atomic>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <type_traits>
namespace sc {
static_assert(std::atomic<uint64_t>::is_always_lock_free);
static_assert(std::atomic<float>::is_always_lock_free);
struct Stereo { float l, r; };
struct Tap { Stereo value; uint64_t frame; };
template<class T, uint64_t N> class Ring final {
    static_assert(N>=2 && (N & (N-1))==0 && N < (uint64_t(1)<<32));
    static_assert(std::is_trivially_copyable_v<T>);
    alignas(128) std::atomic<uint64_t> head{0};
    alignas(128) std::atomic<uint64_t> tail{0};
    alignas(128) std::array<T,N> slots{};
public:
    // Only the producer calls space/write. Each lambda must be non-throwing.
    uint32_t space() const noexcept {
        const auto h=head.load(std::memory_order_relaxed);
        return uint32_t(N-(h-tail.load(std::memory_order_acquire)));
    }
    template<class F> uint32_t write(uint32_t want,F&& fill) noexcept {
        const uint64_t h=head.load(std::memory_order_relaxed);
        const uint32_t n=std::min(want,uint32_t(N-(h-tail.load(std::memory_order_acquire))));
        for(uint32_t i=0;i<n;++i) fill(slots[(h+i)&(N-1)],i);
        if(n) head.store(h+n,std::memory_order_release);
        return n;
    }
    template<class F> uint32_t read(uint32_t want,F&& take) noexcept {
        const uint64_t t=tail.load(std::memory_order_relaxed);
        const uint32_t n=std::min(want,uint32_t(head.load(std::memory_order_acquire)-t));
        for(uint32_t i=0;i<n;++i) take(static_cast<const T&>(slots[(t+i)&(N-1)]),i);
        if(n) tail.store(t+n,std::memory_order_release);
        return n;
    }
    uint32_t approximate() const noexcept {
        auto t=tail.load(std::memory_order_acquire);
        return uint32_t(std::min<uint64_t>(N,head.load(std::memory_order_acquire)-t));
    }
};
}
struct SCDevice final {
    sc::Ring<sc::Stereo,16384> audio;
    sc::Ring<sc::Tap,16384> analysis;
    alignas(128) std::atomic<float> target{0.8f};
    alignas(128) std::atomic<uint64_t> rendered{0}, missing{0}, underruns{0}, drops{0}, invalid{0}, maxTicks{0};
    std::atomic<float> peak{0};
    alignas(128) float gain=0;
    float smooth;
    sc::Stereo last{};
    explicit SCDevice(double hz) noexcept : smooth(float(-std::expm1(-1.0/(hz*0.003)))) {}
    uint32_t render(float* l,float* r,uint32_t count) noexcept;
};
