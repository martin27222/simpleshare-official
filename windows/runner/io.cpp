// WHAT: Umsetzung von `io.h`: Warteschlange auf einem Hilfs-Thread, Antwort über `PostMessage`.
// WHY: Zweck und Grenzen stehen einmal in `io.h`.  Flutter darf nur auf dem Haupt-Thread antworten.
#include "runner/io.h"

#include "runner/messages.h"

namespace {

struct Done {
  Then then;
  flutter::EncodableValue value;
  std::string error;
};

}  // namespace

Io::Io(HWND window) : window_(window), thread_([this] { work(); }) {}

Io::~Io() {
  {
    std::lock_guard<std::mutex> guard(lock_);
    stop_ = true;
  }
  wake_.notify_one();
  thread_.join();
}

void Io::respond(std::shared_ptr<Result> result, Body body) {
  run(std::move(body), [result](flutter::EncodableValue value, std::string error) {
    answer(*result, std::move(value), error);
  });
}

void Io::run(Body body, Then then) {
  {
    std::lock_guard<std::mutex> guard(lock_);
    jobs_.push_back(Job{std::move(body), std::move(then)});
  }
  wake_.notify_one();
}

void Io::work() {
  for (;;) {
    Job job;
    {
      std::unique_lock<std::mutex> guard(lock_);
      wake_.wait(guard, [this] { return stop_ || !jobs_.empty(); });
      if (stop_) {
        return;
      }
      job = std::move(jobs_.front());
      jobs_.pop_front();
    }
    std::string error;
    flutter::EncodableValue value = job.body(error);
    Done* done = new Done{std::move(job.then), std::move(value), std::move(error)};
    // WHY löschen bei Fehlschlag: das Fenster ist schon zu (App endet); niemand holt es ab.
    if (!PostMessage(window_, kIoDone, 0, reinterpret_cast<LPARAM>(done))) {
      delete done;
    }
  }
}

void Io::deliver(LPARAM raw) {
  std::unique_ptr<Done> done(reinterpret_cast<Done*>(raw));
  done->then(std::move(done->value), done->error);
}

void reply(Result& result, const Body& body) {
  std::string error;
  flutter::EncodableValue value = body(error);
  answer(result, std::move(value), error);
}

void answer(Result& result, flutter::EncodableValue value, const std::string& error) {
  if (error.empty()) {
    result.Success(value);
  } else {
    result.Error("native", error);
  }
}
