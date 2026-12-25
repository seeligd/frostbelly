#pragma once
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include "vec.h"

/// Reads the files written by App/Export.swift: little-endian, no padding.
class Reader {
    const uint8_t *p, *end;
public:
    Reader(const void *data, size_t size) : p(static_cast<const uint8_t *>(data)), end(p + size) {}
    const uint8_t *take(size_t n) { if (size_t(end - p) < n) abort(); auto q = p; p += n; return q; }
    int32_t i() { int32_t v; memcpy(&v, take(4), 4); return v; }
    float f() { float v; memcpy(&v, take(4), 4); return v; }
    V3 v3() { float x = f(), y = f(), z = f(); return {x, y, z}; }
    V4 v4() { float x = f(), y = f(), z = f(), w = f(); return {x, y, z, w}; }
    std::string s() { int n = i(); auto q = take(n); return {reinterpret_cast<const char *>(q), size_t(n)}; }
    template <class F> auto list(F each) { std::vector<decltype(each(*this))> out; int n = i(); out.reserve(n); for (int k = 0; k < n; k++) out.push_back(each(*this)); return out; }
};
