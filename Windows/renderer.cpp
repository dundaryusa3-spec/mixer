#include <fstream>
#include <iostream>
#include <iterator>
#include <thread>
#include "Generate.cpp"

namespace {
int prepare(const char* file, const char* start, const char* duration) {
    int count = 0;
    unique_ptr<float, decltype(&free)> audio(audio_read_48k(file, &count), free);
    if (!audio || count < 4800) return 8;
    const int first = int(clamp(atof(start), 0., 43200.) * 48000.);
    if (first < 0 || first > count - 4800) return 8;
    const int n = min(count - first, int(clamp(atof(duration), 1., 300.) * 48000.));
    vector<float> clip(size_t(n) * 2);
    copy_n(audio.get() + first, n, clip.data());
    copy_n(audio.get() + count + first, n, clip.data() + n);
    if (!audio_write_wav("source.wav", clip.data(), n, 48000, WAV_S16)) return 6;
    cout << "frames " << n << endl;
    return 0;
}
}

int main(int argc, char** argv) try {
    if (argc == 2 && string(argv[1]) == "--test") {
        const int code = renderSong(".", "{}", "ignored.wav", false, "", "", "");
        return code == 1 ? 0 : 1;
    }
    if (argc == 5 && string(argv[1]) == "--clip")
        return prepare(argv[2], argv[3], argv[4]);
    if (argc != 2 || string(argv[1]) != "--run") return 1;
    ifstream input("request.json", ios::binary);
    string data((istreambuf_iterator<char>(input)), istreambuf_iterator<char>());
    AceRequest request;
    request_init(&request);
    if (data.size() > 32768 || !request_parse_json(&request, data.c_str())) return 1;
    const bool writePlan = request.lm_mode == "inspire" || request.lm_mode == "format";
    resetMixer();
    atomic<bool> finished{false};
    thread reporter([&] {
        int prev = -1;
        while (!finished.load()) {
            int status = mixerStage();
            if (status != prev) cout << "stage " << (prev = status) << endl;
            this_thread::sleep_for(chrono::milliseconds(200));
        }
    });
    int result = renderSong("../models", data.c_str(), writePlan ? "plan.json" : "out.wav", true,
                            request.task_type == "text2music" ? "" : "source.wav", "", "");
    finished = true;
    reporter.join();
    return result;
} catch (...) { return 7; }
