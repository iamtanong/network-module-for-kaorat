# UDP Network Module with Reliability - Design Document

## Overview

This network module implements UDP packet transmission and reception with reliability mechanisms for a Quantum Processing Unit (QPU) on FPGA (KR-260 board). The module handles:

- **Instruction Reception**: Receives gate operations and measurement instructions from PC
- **Measurement Transmission**: Sends measurement results back to PC
- **Error Detection**: CRC-16 checksum for packet integrity
- **Recovery Mechanism**: NACK-based packet retransmission for failed packets

---

## System Architecture

### High-Level Data Flow

```mermaid
sequenceDiagram
    participant PC as PC (Sender)
    participant FPGA as FPGA (QPU)

    PC->>FPGA: Instruction UDP Packets
    Note over FPGA: Rx Module
    FPGA->>FPGA: CRC Check
    alt Check Passed
        FPGA->>FPGA: SDP RAM (Instr Buffer)
        FPGA->>FPGA: QPU Execution
        FPGA->>FPGA: TDP RAM (Results)
        Note over FPGA: Tx Module
        FPGA->>FPGA: CRC Generate
        FPGA->>PC: Measurement UDP Packets
    else Check Failed
        FPGA->>PC: NACK (Error)
    end
```

```txt
PC (Sender)                          FPGA (QPU)
    |                                   |
    +---Instruction UDP Packets---->   Rx Module
                                        |
                                    [CRC Check]
                                        |
                                    SDP RAM (Instr Buffer)
                                        |
                                    QPU Execution
                                        |
                                    TDP RAM (Measurement Results)
                                        |
                                    Tx Module
                                        |
                                    [CRC Generate]
                                        |
    +<---Measurement UDP Packets----    |
    |
    (NACK if error)
```

---

## Packet Format

### UDP Payload Structure (Both RX and TX)

```txt
+----------+------------+---------------+----------+----------+
| Msg ID   | Sequence   | Total Pkts    | Payload  | CRC-16   |
| (8 bits) | ID (12b)   | (12 bits)     | (32 bits)| (16 bits)|
+----------+------------+---------------+----------+----------+
Total: 10 bytes
```

### NACK Packet (Error Recovery)

```txt
+----------+------------+----------+
| Msg ID   | Sequence   | CRC-16   |
| (8 bits) | ID (12 b)  | (16 bits)|
+----------+------------+----------+
Total: 4 bytes (indicates retry request for that sequence)
```

---

## Module Specifications

### Rx Module (Receive Instructions)

**Inputs:**

- `clk` - System clock
- `rst` - Reset signal
- `udp_data_valid` - UDP data valid flag
- `udp_payload[79:0]` - UDP payload (80 bits = 10 bytes)

**Outputs:**

- `ram_we` - SDP RAM write enable
- `ram_addr[9:0]` - SDP RAM write address (0-1023 for 1000 instructions)
- `ram_din[31:0]` - SDP RAM write data (instruction payload)
- `nack_valid` - NACK packet valid (error detected)
- `nack_msg_id[7:0]` - NACK message ID
- `nack_seq_id[11:0]` - NACK sequence ID (failed packet)

**Functionality:**

1. Receive UDP packet (10 bytes)
2. Extract: Message ID, Sequence ID, Total Packets, 32-bit Payload, CRC-16
3. Verify CRC-16 checksum
   - If **CRC fails**: Generate NACK(Msg ID, Seq ID), no RAM write
   - If **CRC passes**: Write payload to SDP RAM at address = Sequence ID
4. Buffer tracking (optional: detect gap in sequences)
5. Retry handling: Accept retransmitted packets with same Sequence ID

**State Machine:**

```txt

IDLE → RECEIVE → CRC_CHECK → (PASS: WRITE_RAM / FAIL: SEND_NACK) → IDLE

```

---

### Tx Module (Send Measurements)

**Inputs:**

- `clk` - System clock
- `rst` - Reset signal
- `meas_done` - Measurement complete signal from QPU controller
- `meas_n[3:0]` - Number of qubits measured (log2, max 10)
- `nack_valid` - NACK packet received
- `nack_msg_id[7:0]` - NACK message ID
- `nack_seq_id[11:0]` - NACK sequence ID
- `tdp_ram_dout[31:0]` - TDP RAM read data

**Outputs:**

- `tdp_ram_en` - TDP RAM read enable
- `tdp_ram_addr[9:0]` - TDP RAM read address
- `udp_payload_valid` - UDP payload valid (ready to transmit)
- `udp_payload[79:0]` - UDP payload (10 bytes)
- `tx_busy` - Module busy transmitting

**Functionality:**

1. Wait for `meas_done` signal
2. Receive `meas_n` (4-bit: 0-10 qubits → 1-1024 results)
3. Calculate Total Packets = 2^meas_n
4. Generate Message ID (incremented per session)
5. For each Sequence ID (0 to Total-1):
   - Read from TDP RAM at address = Sequence ID
   - Construct packet: (Msg ID, Seq, Total, Payload, CRC-16)
   - Transmit UDP packet
   - Track transmission
6. On NACK reception:
   - If Message ID matches current session:
     - Retransmit packet at Sequence ID from TDP RAM
     - Retry up to 3 attempts with 100ms timeout
   - If Message ID doesn't match: ignore (old session)

**State Machine:**

```txt

IDLE → WAIT_DONE → TRANSMIT_LOOP → SEND_PACKET → WAIT_ACK/NACK →
(NACK: RETRY_LOGIC → RESEND / COMPLETE: IDLE)

```

---

## CRC-16 Module (Utility)

**Algorithm**: CRC-16-CCITT (0x1021 polynomial)

**Function**:

- Input: Data stream (variable length)
- Output: 16-bit CRC checksum

**Usage in Rx**: Verify CRC of received packet
**Usage in Tx**: Generate CRC for outgoing packet

---

## Memory Mapping

### SDP RAM (Instruction Buffer)

- **Width**: 32 bits (one instruction)
- **Depth**: 1024 addresses (0-1023)
- **Capacity**: 1000 instructions max (as per spec)
- **Write Port**: Connected to Rx Module
- **Read Port**: Connected to QPU Executor

### TDP RAM (Measurement Results)

- **Width**: 32 bits (one measurement result)
- **Depth**: 1024 addresses (0-1023, supports up to 2^10=1024 qubits)
- **Write Port**: Connected to QPU Executor
- **Read Port**: Connected to Tx Module

---

## Recovery Mechanism

### Retry Policy

- **Max Retries**: 3 attempts per packet
- **Timeout**: 100ms per retry attempt
- **Total Max Time**: ~500ms per failed packet before giving up

### Sequence for Failed Packet

**Rx Side:**

```mermaid
graph TD
    %% Nodes
    START([Packet Received]) --> CRC{CRC Check}

    CRC -- PASS --> RAM[Write to RAM]

    CRC -- FAIL --> NACK[Send NACK<br/>Msg ID, Seq ID]

    NACK --> WAIT[Wait for retransmit]

    WAIT --> RETRY[Packet Retransmitted<br/>same Seq ID]

    %% The Loop
    RETRY --> CRC

    %% Dark Mode Friendly Styling
    %% We use deep background fills, bright borders, and WHITE text.
    style CRC fill:#4d3800,stroke:#ffc107,stroke-width:2px,color:#ffffff
    style RAM fill:#1b4721,stroke:#28a745,stroke-width:2px,color:#ffffff
    style NACK fill:#4c1d1d,stroke:#dc3545,stroke-width:2px,color:#ffffff
```

**Tx Side:**

```mermaid
graph TD
%% Nodes
START([NACK Received]) --> MATCH{Match<br/>Message ID?}

    MATCH -- NO --> IGNORE[Ignore<br/>Old Session]

    MATCH -- YES --> FETCH[Fetch packet from<br/>TDP RAM at Seq ID]

    FETCH --> RETRANS[Retransmit<br/>Attempt count++]

    RETRANS --> ATTEMPT{Attempt < 3?}

    ATTEMPT -- YES --> WAIT[Wait 100ms]
    WAIT --> START

    ATTEMPT -- NO --> LOG[Log Error<br/>Move next packet]

    %% Dark Mode Styling
    style MATCH fill:#4d3800,stroke:#ffc107,stroke-width:2px,color:#ffffff
    style ATTEMPT fill:#4d3800,stroke:#ffc107,stroke-width:2px,color:#ffffff
    style LOG fill:#4c1d1d,stroke:#dc3545,stroke-width:2px,color:#ffffff
    style IGNORE fill:#333333,stroke:#999999,stroke-width:2px,color:#ffffff
    style RETRANS fill:#1b3a4b,stroke:#3498db,stroke-width:2px,color:#ffffff
    style FETCH fill:#1b3a4b,stroke:#3498db,stroke-width:2px,color:#ffffff
```

---

## Timing and Performance

### Rx Module

- **Packet Reception**: UDP stack independent (assumes packet already received)
- **CRC Verification**: < 1 clock cycle (combinational)
- **RAM Write**: 1 clock cycle
- **NACK Generation**: < 2 clock cycles

### Tx Module

- **Initialization**: 2-3 clock cycles
- **Per Packet**:
  - RAM read: 1 cycle latency
  - CRC calculation: < 1 cycle (combinational)
  - Packet ready: 3-5 cycles per packet
- **Total Time for N packets**: ~5N + initialization cycles

### Example: Measuring 10 qubits (2^10 = 1024 results)

- **Total packets to send**: 1024
- **Estimated time**: ~5120 cycles (at 100MHz ≈ 51.2µs)

---

## Registers and Signals Summary

### Rx Registers

- `msg_id_rx` - Current message ID being received
- `seq_id_rx` - Current sequence ID
- `total_rx` - Total packets in this message
- `payload_rx` - Received 32-bit payload
- `crc_rx` - Received CRC-16
- `buffer[1023]` - Received sequence tracker (optional)

### Tx Registers

- `msg_id_tx` - Current message ID being sent
- `seq_id_tx` - Current sequence being transmitted (0 to Total-1)
- `total_tx` - Total packets to send (2^meas_n)
- `retry_count` - Retransmission attempt counter
- `retry_timeout` - Timeout counter for retry

---

## Testing Strategy

1. **Unit Tests**:
   - CRC-16 correctness with known vectors
   - Packet parsing (extraction of fields)
   - RAM read/write operations

2. **Integration Tests**:
   - Send N packets, verify all written to SDP RAM
   - Receive measurement results, verify TDP RAM reads
   - Inject CRC errors, verify NACK generation
   - Simulate NACK, verify retransmission

3. **System Tests**:
   - End-to-end: Instruction → Execute → Measurement → Transmit
   - Stress: 1000 instruction packets + measurement results
   - Error injection: Random packet loss, CRC corruption

---

## Future Enhancements

1. **Timeout Implementation**: Add watchdog timer for stuck packets
2. **Acknowledgment (ACK)**: For Tx to confirm receipt (instead of fire-and-forget)
3. **Multi-Session Pipelining**: Handle multiple message IDs simultaneously
4. **Adaptive Retry**: Adjust retry count/timeout based on network conditions
5. **Statistics**: Track packet loss rate, retry statistics for debugging

---

## File Structure

```txt

network/
├── NETWORK_DESIGN.md (This file)
├── crc16.v (CRC-16 utility module)
├── rx_module.v (Receive module)
├── tx_module.v (Transmit module)
├── network_top.v (Top-level wrapper)
└── tb_network.v (Testbench)

```

---

## References

- CRC-16-CCITT: Polynomial 0x1021, Initial 0xFFFF
- UDP Protocol: RFC 768
- FPGA Implementation: Xilinx KR-260 (Zynq UltraScale+ MPSoC)
