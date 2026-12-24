-- One L3 worker that fails on purpose: the main state must receive the error.
error("worker exploded")
