CFLAGS = -O0 -g -Wall -Wno-unused-result
LDLIBS_THREAD = -lpthread
all: dyn_deadlock dyn_thrash dyn_slowcall dyn_netserver dyn_netclient dyn_timed dyn_exitlock
dyn_exitlock: dyn_exitlock.c
	$(CC) $(CFLAGS) -o $@ $< $(LDLIBS_THREAD)
dyn_timed: dyn_timed.c
	$(CC) $(CFLAGS) -o $@ $< $(LDLIBS_THREAD)
dyn_deadlock: dyn_deadlock.c
	$(CC) $(CFLAGS) -o $@ $< $(LDLIBS_THREAD)
dyn_thrash: dyn_thrash.c
	$(CC) $(CFLAGS) -o $@ $<
dyn_slowcall: dyn_slowcall.c
	$(CC) $(CFLAGS) -o $@ $<
dyn_netserver: dyn_netserver.c
	$(CC) $(CFLAGS) -o $@ $<
dyn_netclient: dyn_netclient.c
	$(CC) $(CFLAGS) -o $@ $<
clean:
	rm -f dyn_deadlock dyn_thrash dyn_slowcall dyn_netserver dyn_netclient dyn_timed dyn_exitlock
