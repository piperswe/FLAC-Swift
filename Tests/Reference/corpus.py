"""A deterministic stereo PCM signal with strong inter-channel correlation."""
import struct
import sys

with open(sys.argv[1], "wb") as output:
    for i in range(9253):
        sample = ((i * 73) % 431 - 215) * 83
        output.write(struct.pack("<hh", sample, sample + (i % 13)))
