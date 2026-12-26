#include "../src/tuning_lab_snapshot.h"
#include <cassert>
#include <fstream>
#include <sstream>
#include <vector>
int main(int argc, char** argv) {
    tune_lab::Bench b;
    b.levels.full();
    b.levels.turbo = true;
    b.start(false);
    for (int i=0; i<10000 && b.running(); ++i) b.advance(0.01);
    assert(b.phase == tune_lab::Phase::Complete);
    const auto s = tune_lab::snapshot(b);
    std::istringstream input(s);
    std::string line; int count=0;
    while (std::getline(input,line)) {
        if (line.empty() || line[0]=='#' || line.rfind("field\t",0)==0) continue;
        std::istringstream row(line);
        std::vector<std::string> cols;
        std::string cell;
        while (std::getline(row,cell,'\t')) cols.push_back(cell);
        assert(cols.size()==6);
        const auto offset=std::stoull(cols[2],nullptr,16);
        const auto addr=std::stoull(cols[3],nullptr,16);
        const auto size=std::stoull(cols[4]);
        assert(offset+size<=sizeof b);
        assert(addr==reinterpret_cast<std::uintptr_t>(&b)+offset);
        if (cols[0]=="levels.engine") {
            assert(offset==offsetof(tune_lab::Bench,levels)+offsetof(tune_lab::Levels,engine));
            assert(cols[5]=="100");
        }
        ++count;
    }
    assert(count==14);
    if (argc>1) { std::ofstream out(argv[1]); out<<s; assert(out.good()); }
}
