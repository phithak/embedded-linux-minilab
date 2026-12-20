.PHONY: all clean

all: iot-telemetryd

iot-telemetryd: iot_telemetryd.c
	$(CC) $(CFLAGS) -Wall -Wextra -Werror $(LDFLAGS) -o $@ $< -lmbedcrypto

clean:
	rm -f iot-telemetryd
