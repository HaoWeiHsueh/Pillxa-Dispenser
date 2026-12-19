# 双电机堵转上报参考实现

配合 [Pillxa Test 联调单](../../docs/hardware-stall.md) 使用。本目录是新写的 C11 协议样例，无电机、引脚或实物控制代码。它不包含 04 号机原有固件，不能单独烧录。上位机基线为 `a0c7c6b`。

## 接入时需要的真实工程信息

请先核实控制板型号、当前编译配置、堵转判定函数、按键去抖事件、清障完成判据、非易失存储和蓝牙串口发送队列。未经验证不要用现成的开舱、复位或清理按钮代替。实际停机保护必须独立于蓝牙通道。

1. 为 2、3 号电机各保留一个独立的 `StallReport`。调用 `stall_init` 传入对应电机和该设备已持久化的最大序号。所有接口在同一事件循环串行调用，不能从不同中断并发写入。
2. 现有固件检测到一次新堵转，先完成本机安全处理，为该电机可靠地预留并持久化新序号，再调用 `stall_begin`。连续采样到同一故障不能反复分配新号。掉电后如果仍有未解除故障，确认状态后分配新号重新报警。不能从零重置、回绕或复用序号。
3. 去抖后的实体按键事件调用 `stall_button`，保存当次序号。只有该次处理完成、传感器和驱动状态已核实后，才把结果交给 `stall_verify`。成功处理函数调用本身不代表解除，要以设备实际判定值为准。未解除传 false，保留报警，需再次按键。禁止仅凭按键、超时或收到串口 ACK 当作解除。
4. 每次事件后尽快调用 `stall_flush`。由固件提供入队函数，须复制完整字节串，长度包含 CRLF，无末尾零字节。队列忙时返回 false 并在后续循环重试。调用成功只表示入队，无法证明平板收到。不要在中断中阻塞等待蓝牙。
5. 蓝牙连接稳定且对端可接收时，对需要同步的故障调用 `stall_resync` 再 flush。它重放当前内存中最近一次故障及其核实结果。无链路事件的板卡还需约定同步触发时机。此样例不跨断电保存故障记录，不提供自动续投或执行机构操作。

## 脱机复测

在本目录执行，编译器需包含对应的 LLVM 后端、wasm-ld 及 Node.js。目标芯片仅用于可移植性检查。

```sh
clang --target=arm-none-eabi -mcpu=cortex-m3 -mthumb -std=c11 -Os -ffreestanding -nostdlib -Wall -Wextra -Werror -c stall_report.c -o stall_report.o
clang --target=wasm32 -std=c11 -Os -ffreestanding -nostdlib -Wall -Wextra -Werror stall_report.c test.c -Wl,--no-entry,--export=test,--export-memory,--allow-undefined -o stall.wasm
node test.cjs stall.wasm
```

测试覆盖无效电机、队列忙重试、仅按下按钮、未解除、错序、两台电机、重连及序号上界。联调时仅用隔离的测试通道，不向正式平板发送模拟报警。
