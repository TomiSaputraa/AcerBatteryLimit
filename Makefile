.PHONY: all kext app clean

all: kext app

kext:
	$(MAKE) -C kext all

app:
	$(MAKE) -C app all

clean:
	$(MAKE) -C kext clean
	$(MAKE) -C app clean
