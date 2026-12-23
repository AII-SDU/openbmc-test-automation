*** Settings ***
Resource    ast.resource
Test Tags    AST2600_Acceptance    boot_sol_logs
Test Teardown    Controller.Logout

*** Test Cases ***
BT-04 Three Boot States Across BMC Reset
    [Tags]    BT-04    MAINTENANCE    BMC_REBOOT    BOOT_PERSIST
    Require Switch    MAINTENANCE    BMC_REBOOT    BOOT_PERSIST
    Controller.Login
    Boot Round Trip    persist

SOL-02 Record Boot Console During Host Restart
    [Tags]    SOL-02    MAINTENANCE    HOST_POWER    SOL_BOOT
    Require Switch    MAINTENANCE    HOST_POWER    SOL_BOOT
    Controller.Login
    Record Console    reboot

SOL-03 Retry Count Across BMC Reset
    [Tags]    SOL-03    MAINTENANCE    BMC_REBOOT    SOL_PERSIST
    Require Switch    MAINTENANCE    BMC_REBOOT    SOL_PERSIST
    Controller.Login
    Retry Round Trip    persist

LG-03 Log Export Persistence And Rotation
    [Tags]    LG-03    MAINTENANCE    BMC_REBOOT    LOG_BACKUP
    Require Switch    MAINTENANCE    BMC_REBOOT    LOG_BACKUP
    Controller.Login
    Log Persistence

LG-03 Authorized Verified Log Clear
    [Tags]    LG-03    MAINTENANCE    LOG_CLEAR
    Require Switch    MAINTENANCE    LOG_CLEAR
    Controller.Login
    Clear Verified Logs


