// Runs the authors' §5.3.1 security experiment (tests/security/security.cpp, unchanged) on a
// slice of plaintext mantissas [start, end) in a single process, so that builds made with
// different compilers and flags can be compared on identical work.
// Output: tests/security/mantissas_overall_<start>-<end>.csv (written by the authors' compute()),
// plus a histogram of the per-ciphertext maximum count on stdout.
#include <vector>
#include <fstream>
#include <iostream>
#include <unordered_map>
#include <string>
#include <map>
#include <cstdlib>
#include <mpi.h>
#include "hfloat.hpp"

#define main authors_security_main   // keep the authors' MPI driver out of the way
#include "../libhear/tests/security/security.cpp"
#undef main

int main(int argc, char **argv)
{
    if (argc != 3) { std::cerr << "usage: security_slice <start> <end>\n"; return 1; }
    int start = std::atoi(argv[1]), end = std::atoi(argv[2]);
    std::vector<uint64_t> best = compute(start, end);
    std::map<uint64_t, uint64_t> hist;
    for (uint64_t v : best) hist[v]++;
    for (const auto &kv : hist)
        std::cout << "max count " << kv.first << ": " << kv.second << " ciphertexts\n";
    return 0;
}
