# AST2600 OpenBMC Test Automation 验收套件

2026-12-22。此处的安全引导指 SD 和 PXE 等启动源选择。38 个编号按实际 Test Case 标签映射。需要外部条件的部分单独计分，Skip 和 dryrun 不计入实机通过率。

## 分级运行

从 openbmc-test-automation 根目录运行，每次使用独立的空输出目录。首条命令完全离线。后续命令仅在获得相应授权和安全终端后使用。示例文件只含目标和非敏感选项，禁止将密码放入命令、变量文件或报告。

~~~bash
umask 077
a=acceptance/ast2600
r=.venv310/bin/robot
o=../results/bmc229-20261222-robot-suite
$r --dryrun -d "$o/dryrun" "$a"/*.robot
$r -A "$a/ast2600.args.example" --exitonfailure -d "$o/read" -i Read_Only "$a"/*.robot
$r -A "$a/ast2600.args.example" --exitonfailure -d "$o/live" -v WRITES:ON "$a"/test_acceptance_{readonly,energy,interfaces,management}.robot
$r -A "$a/ast2600.args.example" -d "$o/ffdc" -i FFDC-04 "$a"/*.robot
$r -A "$a/ast2600.args.example" -d "$o/boot" -i BT-04 -v MAINTENANCE:ON -v BMC_REBOOT:ON -v BOOT_PERSIST:ON "$a"/test_acceptance_boot_sol_logs.robot
~~~

## 实施与判定

- 保留原四套 Robot 用例和能源、功率、恢复判据。ast.resource 引用上游 lib/list_utils.robot 的 Intersect Lists 校验本地启动目标。Controller 是 Ast.py 的本地传输和平台校验适配器，负责 Redfish OEM 认证、SSH、SCP、IPMI 和诊断采集。只允许显式指定 192.168.63.229，核对 SSH 指纹和 Manager UUID。实验网 HTTPS 未验证证书。终端隐藏输入仅进程内保存，ipmitool 使用 -E，登录错误会阻止继续登录。无终端或空目标不连接。
- IF-02 错密子项需 NEGATIVE_ONCE 和 NEGATIVE_USER 指定 qa_neg_ 前缀的专用只读测试账号，锁定阈值须为零。禁止使用维护账号。IF-03 核 11 个响应头，允许 HSTS preload。IF-08 通道 2 在该机型不适用。
- WRITES 允许 IF-04、EN-04、TH-02、NW-02、LG-02、SOL-03、FFDC-03 的非重启操作。查看 observations.jsonl 中的原值、变更、恢复与偏差。EN-04 的 Prerequisite 只代表能力检查，完整管理配置需 0→350 W、激活、双端 NoAction、停用及恢复，至少保留 30 W 余量，不证明硬件限功。NW-02 只使用当前唯一 DHCP DNS 和 example.com，不设 IP。LG-02 要求空库，单次创建并按归属清理，记录 JSON 与二进制附件状态。FFDC-03 只对已核定配额的构建开放。FFDC-04 在隔离子测试触发预期失败，父测试核实采集。
- 维护项只选单个用例，开关值为 ON。旧 power 需要 MAINTENANCE、HOST_POWER，BMC 重启另需 BMC_REBOOT。AC 手动准备和核验需要 MAINTENANCE、AC_WINDOW 和相应 MANUAL_AC_ENABLE 或 MANUAL_AC_VERIFY_ENABLE。准备成功会暂留策略，需在核验后恢复原策略。准备不计 AC 恢复通过。
- 按 2026-12-22 项目口径，BT-04 的 BMC 侧读写、同步、重启持久化为 PASS，BIOS 消费和清零另列外部依赖。本轮未实测。SOL-01 会话需 SOL_SESSION。SOL-02 需 MAINTENANCE、HOST_POWER、SOL_BOOT，录制主机重启串口，仅留摘要与启动标记。SOL-03 重启持久化需 MAINTENANCE、BMC_REBOOT、SOL_PERSIST。
- LG-03 持久化需 MAINTENANCE、BMC_REBOOT、LOG_BACKUP 和独立 0700 目录 PRIVATE_BACKUP_DIR。备份使用 AES-GCM，文件前 12 字节为 nonce，AAD 为目标 IP 字节，独立目录中的同名 .key 用于恢复。轮转实证另需 ROTATION_FIXTURE。清除独立要求 MAINTENANCE、LOG_CLEAR、PRIVATE_BACKUP_DIR 和 APPROVED_LOG_SHA256 指定已核准的明文快照摘要。不得用于未授权历史记录。
- 外部条件用例按标签启用 MAINTENANCE 和对应开关，FIXTURE_DIR 指向绝对路径，提供编号.json，含 target、case、24 小时内的 epoch 和 Ast.verify_fixture 所列分项字段。TH-03、NW-03、BT-02/03、PW-04 及 LG-03 轮转仅核验外部观测和现场读数，不自行注入故障、切网、执行介质启动、断 AC 或填满日志。缺少条件则跳过。

## 38 项编号与 58 个 Robot Test Case

每个编号仅列一行。按 8 个 Robot 源文件逐例提取文件名、完整用例名和用例级 `[Tags]`，保留标签原有顺序及拼写。套件级 `Test Tags` 另见各文件头。同一编号有多个用例时，按三列中的相同序号对应。

TH-03 需受控故障证据，NW-03 需带外恢复路径，BT-02 和 BT-03 分别需真实 SD 和 PXE 启动证据。PW-04 的策略读写、重启持久化与实际 AC 断电恢复分别判定。实际断电恢复需维护窗、AC 授权和外部观测，准备步骤通过不能替代恢复验证。

| 编号 | Robot 文件 | Test Case | 用例级 [Tags] |
|---|---|---|---|
| IF-01 | 1. `test_acceptance_readonly.robot` | 1. `REST Interface Authentication And Resource Access` | 1. `IF-01, REST, Interface` |
| IF-02 | 1. `test_acceptance_interfaces.robot`<br>2. `test_acceptance_interfaces.robot` | 1. `IF-02 Reject Missing Empty Invalid And Revoked Authentication`<br>2. `IF-02 Dedicated Account Single Rejection` | 1. `IF-02, Read_Only`<br>2. `IF-02, NEGATIVE_ONCE` |
| IF-03 | 1. `test_acceptance_interfaces.robot` | 1. `IF-03 Eleven HTTP Security Headers` | 1. `IF-03, Read_Only` |
| IF-04 | 1. `test_acceptance_interfaces.robot` | 1. `IF-04 Cross Interface Boot Override Round Trip` | 1. `IF-04, WRITES` |
| IF-05 | 1. `test_acceptance_readonly.robot` | 1. `IPMI Interface Cipher 17 Access` | 1. `IF-05, IPMI, Interface` |
| IF-06 | 1. `test_acceptance_readonly.robot`<br>2. `test_acceptance_readonly.robot`<br>3. `test_acceptance_readonly.robot`<br>4. `test_acceptance_readonly.robot` | 1. `IPMI Sensor Read Access`<br>2. `IPMI SDR Read Access`<br>3. `IPMI SEL Read Access`<br>4. `IPMI FRU Read Access` | 1. `IF-06, IPMI, Interface, Inventory, Read_Only`<br>2. `IF-06, IPMI, Interface, Inventory, Read_Only`<br>3. `IF-06, IPMI, Interface, Inventory, Read_Only`<br>4. `IF-06, IPMI, Interface, Inventory, Read_Only` |
| IF-07 | 1. `test_acceptance_interfaces.robot` | 1. `IF-07 Device Identity And Controller Readiness` | 1. `IF-07, Read_Only` |
| IF-08 | 1. `test_acceptance_readonly.robot`<br>2. `test_acceptance_readonly.robot` | 1. `IPMI Channel 1 Authentication Capability`<br>2. `IPMI Channel 2 Authentication Capability` | 1. `IF-08, IPMI, Interface, Channel_Authentication, Read_Only`<br>2. `IF-08, IPMI, Interface, Channel_Authentication, Read_Only` |
| IF-09 | 1. `test_acceptance_readonly.robot` | 1. `SSH Interface Command Execution` | 1. `IF-09, SSH, Interface` |
| IF-10 | 1. `test_acceptance_readonly.robot` | 1. `Remote Diagnostic File Transfer Via SCP` | 1. `IF-10, SSH, SCP, Interface, FFDC, Read_Only` |
| PW-01 | 1. `test_acceptance_readonly.robot` | 1. `Power State Remote Monitoring` | 1. `PW-01, Power, Monitor` |
| PW-02 | 1. `test_acceptance_power.robot` | 1. `Remote Power On And Cross Interface Verification` | 1. `PW-02, PW_02, State_Changing` |
| PW-03 | 1. `test_acceptance_power.robot`<br>2. `test_acceptance_power.robot`<br>3. `test_acceptance_power.robot`<br>4. `test_acceptance_power.robot`<br>5. `test_acceptance_power.robot` | 1. `Graceful Shutdown And Cross Interface Verification`<br>2. `Force Off And Cross Interface Verification`<br>3. `Graceful Restart With Transition Evidence`<br>4. `Force Restart With Transition Evidence`<br>5. `Power Cycle With Transition Evidence` | 1. `PW-03, PW_03, State_Changing`<br>2. `PW-03, PW_03, State_Changing`<br>3. `PW-03, PW_03, State_Changing`<br>4. `PW-03, PW_03, State_Changing`<br>5. `PW-03, PW_03, State_Changing` |
| PW-04 | 1. `test_acceptance_manual_gated.robot`<br>2. `test_acceptance_power.robot`<br>3. `test_acceptance_power.robot`<br>4. `test_acceptance_power.robot`<br>5. `test_acceptance_power_ac_manual.robot`<br>6. `test_acceptance_power_ac_manual.robot` | 1. `PW-04 Confirm AC Loss Round`<br>2. `Power Restore Policy Round Trip`<br>3. `Power Restore Policy Persists Across BMC Reboot`<br>4. `Power Restore Behavior After AC Loss`<br>5. `Prepare Policy For Manual AC Removal`<br>6. `Verify Recovery After Manual AC Restoration` | 1. `PW-04, MAINTENANCE, AC_WINDOW`<br>2. `PW-04, PW_04, State_Changing`<br>3. `PW-04, PW_04, State_Changing, BMC_Reboot`<br>4. `PW-04, PW_04, Requires_PDU`<br>5. `PW-04, Manual_AC_Preparation`<br>6. `PW-04, Manual_AC_Recovery` |
| EN-01 | 1. `test_acceptance_energy.robot`<br>2. `test_acceptance_readonly.robot` | 1. `Redfish Power And Current Sensor Values`<br>2. `Power And Energy Sensor Remote Monitoring` | 1. `EN-01, EN_01`<br>2. `EN-01, Energy, Monitor, Redfish` |
| EN-02 | 1. `test_acceptance_energy.robot` | 1. `IPMI PSU Power Current And Voltage Values` | 1. `EN-02, EN_02` |
| EN-03 | 1. `test_acceptance_energy.robot`<br>2. `test_acceptance_readonly.robot` | 1. `DCMI Power Statistics Repeated Samples`<br>2. `DCMI Power Reading` | 1. `EN-03, EN_03`<br>2. `EN-03, Energy, Monitor, DCMI` |
| EN-04 | 1. `test_acceptance_energy.robot`<br>2. `test_acceptance_management.robot` | 1. `Power Cap Read Only Capability Inspection`<br>2. `EN-04 Reversible 350W Power Limit` | 1. `EN-04, Prerequisite, EN_04_Prerequisite_Only`<br>2. `EN-04, WRITES` |
| TH-01 | 1. `test_acceptance_readonly.robot` | 1. `Thermal Remote Monitoring` | 1. `TH-01, Thermal, Monitor` |
| TH-02 | 1. `test_acceptance_management.robot` | 1. `TH-02 Medium Fan Response And Auto Recovery` | 1. `TH-02, WRITES` |
| TH-03 | 1. `test_acceptance_manual_gated.robot` | 1. `TH-03 Verify Controlled Fan Fault And Recovery` | 1. `TH-03, MAINTENANCE, FAULT_FIXTURE` |
| NW-01 | 1. `test_acceptance_readonly.robot` | 1. `Network Remote Monitoring` | 1. `NW-01, Network, Monitor` |
| NW-02 | 1. `test_acceptance_management.robot` | 1. `NW-02 DHCP DNS And Hostname Round Trip` | 1. `NW-02, WRITES` |
| NW-03 | 1. `test_acceptance_manual_gated.robot` | 1. `NW-03 Verify Out Of Band Network Recovery` | 1. `NW-03, MAINTENANCE, NETWORK_FIXTURE` |
| BT-01 | 1. `test_acceptance_readonly.robot` | 1. `Boot Source Override Capability Monitoring` | 1. `BT-01, Boot_Source, Monitor` |
| BT-02 | 1. `test_acceptance_manual_gated.robot` | 1. `BT-02 Confirm Physical SD Boot` | 1. `BT-02, MAINTENANCE, SD_BOOT` |
| BT-03 | 1. `test_acceptance_manual_gated.robot` | 1. `BT-03 Confirm PXE Boot` | 1. `BT-03, MAINTENANCE, PXE_BOOT` |
| BT-04 | 1. `test_acceptance_boot_sol_logs.robot` | 1. `BT-04 Three Boot States Across BMC Reset` | 1. `BT-04, MAINTENANCE, BMC_REBOOT, BOOT_PERSIST` |
| LG-01 | 1. `test_acceptance_readonly.robot` | 1. `Event Log Remote Monitoring` | 1. `LG-01, Log, Monitor` |
| LG-02 | 1. `test_acceptance_management.robot` | 1. `LG-02 Standard Temperature SEL Lifecycle` | 1. `LG-02, WRITES` |
| LG-03 | 1. `test_acceptance_boot_sol_logs.robot`<br>2. `test_acceptance_boot_sol_logs.robot` | 1. `LG-03 Log Export Persistence And Rotation`<br>2. `LG-03 Authorized Verified Log Clear` | 1. `LG-03, MAINTENANCE, BMC_REBOOT, LOG_BACKUP`<br>2. `LG-03, MAINTENANCE, LOG_CLEAR` |
| SOL-01 | 1. `test_acceptance_readonly.robot`<br>2. `test_acceptance_readonly.robot` | 1. `SOL Configuration Monitoring`<br>2. `SOL Session Activation And Clean Deactivation` | 1. `SOL-01, SOL, Debug`<br>2. `SOL-01, SOL, Debug, Session` |
| SOL-02 | 1. `test_acceptance_boot_sol_logs.robot` | 1. `SOL-02 Record Boot Console During Host Restart` | 1. `SOL-02, MAINTENANCE, HOST_POWER, SOL_BOOT` |
| SOL-03 | 1. `test_acceptance_boot_sol_logs.robot`<br>2. `test_acceptance_management.robot` | 1. `SOL-03 Retry Count Across BMC Reset`<br>2. `SOL-03 Retry Count Round Trip` | 1. `SOL-03, MAINTENANCE, BMC_REBOOT, SOL_PERSIST`<br>2. `SOL-03, WRITES` |
| FFDC-01 | 1. `test_acceptance_readonly.robot` | 1. `FFDC Basic Diagnostic Command Collection` | 1. `FFDC-01, FFDC, Debug` |
| FFDC-02 | 1. `test_acceptance_readonly.robot` | 1. `FFDC System Journal Collection` | 1. `FFDC-02, FFDC, Debug, Security` |
| FFDC-03 | 1. `test_acceptance_management.robot` | 1. `FFDC-03 Verify Diagnostic Archives And Cleanup` | 1. `FFDC-03, WRITES` |
| FFDC-04 | 1. `test_acceptance_management.robot` | 1. `FFDC-04 Controlled Failure Captures Diagnostics` | 1. `FFDC-04, Read_Only` |
