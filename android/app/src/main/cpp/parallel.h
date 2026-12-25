#pragma once
#include <atomic>
#include <thread>
#include <vector>

/// Runs `each(0..<n)` across the CPU. Only used while loading.
template <class F> void parallel(int n, F each) {
    int count = std::min(n, std::max(1, int(std::thread::hardware_concurrency())));
    std::atomic<int> next{0}; int chunk = std::max(1, n / (count * 8));
    auto work = [&] { for (int from; (from = next.fetch_add(chunk)) < n;) for (int i = from; i < std::min(n, from + chunk); i++) each(i); };
    std::vector<std::thread> threads; for (int t = 1; t < count; t++) threads.emplace_back(work);
    work(); for (auto &t : threads) t.join();
}
