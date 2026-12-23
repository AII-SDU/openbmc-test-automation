*** Settings ***
Resource    ../../lib/list_utils.robot
Library    Ast.py    WITH NAME    Controller
Library    OperatingSystem
Library    String
Library    Collections

*** Variables ***
${OPENBMC_HOST}    ${EMPTY}
${SYSTEM_ID}    system
${MANAGER_ID}    bmc
${CHASSIS_ID}    SG2042
${HTTP_OK}    200
${HTTP_NO_CONTENT}    204
${HTTPS_PORT}    443
${MAINTENANCE}    OFF
${HOST_POWER}    OFF
${BMC_REBOOT}    OFF
${AC_WINDOW}    OFF

*** Keywords ***
Event Lifecycle
    Require Switch    WRITES
    Controller.Event Lifecycle

Diagnostic Archives
    Require Switch    WRITES
    Controller.Diagnostic Archives

Failure Probe
    Controller.Failure Probe

Log Persistence
    Require Switch    MAINTENANCE    LOG_BACKUP    BMC_REBOOT
    Controller.Log Persistence

Clear Verified Logs
    Require Switch    MAINTENANCE    LOG_CLEAR
    Controller.Clear Verified Logs

Verify Fixture
    [Arguments]    ${case}
    Require Switch    MAINTENANCE
    IF    $case == 'PW-04'
        Require Switch    AC_WINDOW
    END
    Controller.Verify Fixture    ${case}
