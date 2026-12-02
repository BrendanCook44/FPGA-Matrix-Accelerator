import sys
import time

import numpy as np
import serial

# matrix_accelerator.py
# Sends matrices A and B to the FPGA over UART, reads back C = A x B, and compares it with NumPy
# Usage: uv run scripts/matrix_accelerator.py [PORT]   (default COM3)

N = 8
BYTES_PER_ELEMENT = 3
OUTPUT_BYTES = N * N * BYTES_PER_ELEMENT  # 192 for N = 8
BAUD_RATE = 115200
RANDOM_SEED = 12345


def open_serial_port(port, baud_rate):
    # Open the serial port; timeout covers the ~17 ms it takes to receive 192 bytes, with margin
    return serial.Serial(
        port=port,
        baudrate=baud_rate,
        bytesize=serial.EIGHTBITS,
        parity=serial.PARITY_NONE,
        stopbits=serial.STOPBITS_ONE,
        timeout=2,
    )


def send_matrix_data(serial_port, matrix_a, matrix_b):
    # Send A then B, row-major, as raw signed bytes (128 bytes for N = 8)
    a_bytes = np.asarray(matrix_a, dtype=np.int8).tobytes()
    b_bytes = np.asarray(matrix_b, dtype=np.int8).tobytes()
    serial_port.write(a_bytes + b_bytes)


def receive_computed_matrix(serial_port):
    # Read C: N*N elements, BYTES_PER_ELEMENT bytes each, LSB first, row-major, signed
    raw = serial_port.read(OUTPUT_BYTES)

    if len(raw) != OUTPUT_BYTES:
        print(f"Error: received {len(raw)} of {OUTPUT_BYTES} bytes")
        return None

    values = [
        int.from_bytes(raw[n:n + BYTES_PER_ELEMENT], "little", signed=True)
        for n in range(0, OUTPUT_BYTES, BYTES_PER_ELEMENT)
    ]
    return np.array(values, dtype=np.int64).reshape(N, N)


def compare_matrix_results(matrix_a, matrix_b, output_matrix):
    # Golden model: NumPy matrix multiply in 64-bit, independent of the FPGA's accumulator width
    expected = np.asarray(matrix_a, dtype=np.int64) @ np.asarray(matrix_b, dtype=np.int64)
    mismatches = np.argwhere(expected != output_matrix)

    for i, j in mismatches:
        print(f"  Mismatch at C[{i}][{j}]: expected {expected[i, j]}, received {output_matrix[i, j]}")

    return len(mismatches) == 0


def run_test(serial_port, label, matrix_a, matrix_b):
    print(f"Test: {label}")
    serial_port.reset_input_buffer()

    start = time.perf_counter()
    send_matrix_data(serial_port, matrix_a, matrix_b)
    output_matrix = receive_computed_matrix(serial_port)
    elapsed_ms = (time.perf_counter() - start) * 1000

    if output_matrix is None:
        print("  FAIL: no complete result")
        return False

    passed = compare_matrix_results(matrix_a, matrix_b, output_matrix)
    print(f"  {'PASS' if passed else 'FAIL'}: round trip {elapsed_ms:.1f} ms")
    return passed


def main():
    port = sys.argv[1] if len(sys.argv) > 1 else "COM3"
    serial_port = open_serial_port(port, BAUD_RATE)
    print(f"Serial port {port} opened")

    rng = np.random.default_rng(RANDOM_SEED)
    numbered = np.arange(N * N).reshape(N, N)

    tests = [
        ("constant A = -128, B = -128", np.full((N, N), -128), np.full((N, N), -128)),
        ("constant A = -128, B = 127", np.full((N, N), -128), np.full((N, N), 127)),
        ("numbered A x identity B", numbered, np.eye(N, dtype=int)),
        (f"random, seed {RANDOM_SEED}", rng.integers(-128, 128, (N, N)), rng.integers(-128, 128, (N, N))),
    ]

    results = [run_test(serial_port, label, a, b) for label, a, b in tests]

    serial_port.close()
    print(f"Serial port closed. {sum(results)} of {len(results)} tests passed")


if __name__ == "__main__":
    main()
