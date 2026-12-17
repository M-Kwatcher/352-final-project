// hello.cpp - minimal program used to demonstrate signed, verifiable releases.
//
// The release workflow passes the tag name (e.g. v1.0.0) in through
// -DHELLO_VERSION so the binary reports which signed release it came from.
#include <iostream>

#ifndef HELLO_VERSION
#define HELLO_VERSION "dev"
#endif

int main() {
    std::cout << "Hello, world!" << std::endl;
    std::cout << "Version: " << HELLO_VERSION << std::endl;
    return 0;
}
