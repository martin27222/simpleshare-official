// WHAT: Umsetzung von `io.h`: Datei- und Schlüsselbund-Aufträge auf EINEM Hilfs-Thread.
// WHY: Zweck und Grenzen stehen einmal in `io.h`; hier nur die Aufrufe von GLib/GTK.

#include "runner/io.h"

#include <string>

namespace {

struct Job {
  Body body;
  std::function<void(FlValue*)> then;
  FlMethodCall* call = nullptr;
  FlValue* value = nullptr;
  std::string error;
};

void send(FlMethodCall* call, FlMethodResponse* response) {
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(call, response, &error)) {
    g_warning("Antwort an Dart gescheitert: %s", error->message);
  }
}

void send_error(FlMethodCall* call, const std::string& message) {
  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_error_response_new("failed", message.c_str(), nullptr));
  send(call, response);
}

void send_value(FlMethodCall* call, FlValue* value) {
  g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  send(call, response);
}

gboolean finish(gpointer data) {
  Job* job = static_cast<Job*>(data);
  if (job->call != nullptr) {
    if (!job->error.empty()) {
      send_error(job->call, job->error);
    } else {
      send_value(job->call, job->value);
    }
    g_object_unref(job->call);
  } else if (job->error.empty()) {
    job->then(job->value);
  } else {
    g_warning("Auftrag gescheitert: %s", job->error.c_str());
  }
  if (job->value != nullptr) {
    fl_value_unref(job->value);
  }
  delete job;
  return G_SOURCE_REMOVE;
}

void work(gpointer data, gpointer) {
  Job* job = static_cast<Job*>(data);
  job->value = job->body(job->error);
  g_idle_add(finish, job);
}

}  // namespace

Io::Io() : pool_(g_thread_pool_new(work, nullptr, 1, FALSE, nullptr)) {}

Io::~Io() {
  g_thread_pool_free(pool_, FALSE, TRUE);
}

void Io::respond(FlMethodCall* call, Body body) {
  Job* job = new Job();
  job->body = std::move(body);
  job->call = FL_METHOD_CALL(g_object_ref(call));
  g_thread_pool_push(pool_, job, nullptr);
}

void Io::run(Body body, std::function<void(FlValue*)> then) {
  Job* job = new Job();
  job->body = std::move(body);
  job->then = std::move(then);
  g_thread_pool_push(pool_, job, nullptr);
}

void reply(FlMethodCall* call, const Body& body) {
  std::string error;
  FlValue* value = body(error);
  if (error.empty()) {
    send_value(call, value);
  } else {
    send_error(call, error);
  }
  if (value != nullptr) {
    fl_value_unref(value);
  }
}

void reply_error(FlMethodCall* call, const std::string& message) {
  send_error(call, message);
}
