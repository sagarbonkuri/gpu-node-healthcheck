# gpu-node-healthcheck

A simple Bash script to check the health of an NVIDIA GPU server (for example HGX A100/H100/B300 nodes) before returning it to service after a repair.

## What it checks
| Check | Tool | Why |
|---|---|---|
| Driver loaded and GPU count | `nvidia-smi` | A missing GPU usually means it fell off the PCIe bus |
| GPU temperature | `nvidia-smi` | High temps point to airflow, fan or cooling problems |
| Uncorrected ECC errors | `nvidia-smi` | Memory errors are a common RMA reason |
| XID errors | `dmesg` | Driver-reported GPU faults |
| DCGM diagnostics | `dcgmi diag` | NVIDIA's built-in health tests |
| BMC System Event Log | `ipmitool sel elist` | Power, PSU, fan and memory events |

## Usage
```bash
chmod +x gpu_healthcheck.sh
sudo ./gpu_healthcheck.sh 8 1      # expect 8 GPUs, run DCGM quick diag
sudo ./gpu_healthcheck.sh 8 0      # skip DCGM
```

Exit codes: `0` PASS, `1` WARN, `2` FAIL. A log file is saved to `/tmp`.

## How I use it
After a GPU, board or cable replacement I run this before handing the node back. If it fails, the node stays drained, I isolate the fault to one component using the report, and open an RMA with the logs attached.

## Requirements
- Linux with NVIDIA driver (`nvidia-smi`)
- Optional: NVIDIA DCGM (`dcgmi`), `ipmitool`
