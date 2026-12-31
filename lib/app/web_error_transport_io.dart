/// Native half of the [web_error_transport] seam: nothing is ever sent.
void postWebErrorReport(Uri url, String envelope) {}

/// Native half of the [web_error_transport] seam: no JavaScript stacks here.
void deepenWebStackTraces() {}
