*** Settings ***
Documentation    Staged preparation and read-only verification of a human-operated AC-loss test.
Resource    ast.resource
Suite Setup    Require Switch    MAINTENANCE    AC_WINDOW
Suite Teardown   Close Manual AC Connections
Test Tags        AST2600_Acceptance    PW_04

*** Variables ***
${MANUAL_AC_ENABLE}    ${False}
${AC_TEST_POLICY}      AlwaysOn
${AC_PRE_POWER}        On
${MANUAL_AC_VERIFY_ENABLE}        ${False}
${MANUAL_AC_RESTORE_CONFIRMED}    ${False}
${PRE_AC_EVIDENCE}               ${EMPTY}
${AC_OFFLINE_EVIDENCE}           ${EMPTY}
${OPERATOR_RECOVERY_OBSERVATION}    ${EMPTY}

*** Test Cases ***
Prepare Policy For Manual AC Removal
    [Documentation]    Save the baseline, set/read back the policy, and leave it set for the operator.
    ...    PASS means preparation only. The operator must remove all AC inputs before recovery validation.
    [Tags]    PW-04    Manual_AC_Preparation
    [Teardown]    Restore Policy If Preparation Failed
    IF    not ${MANUAL_AC_ENABLE}
        Skip    Explicit MANUAL_AC_ENABLE is required; no settings changed.
    END
    Should Be True    $AC_TEST_POLICY in ['AlwaysOn', 'AlwaysOff', 'LastState']
    Should Be True    $AC_PRE_POWER in ['On', 'Off']
    Controller.Login
    ${system}=    Controller.Get    /redfish/v1/Systems/${SYSTEM_ID}
    ${original_policy}=    Set Variable    ${system.dict}[PowerRestorePolicy]
    Set Test Variable    ${original_policy}
    ${original_power}=    Set Variable    ${system.dict}[PowerState]
    Should Be Equal As Strings    ${original_power}    ${AC_PRE_POWER}
    ${ipmi}=    Run IPMI Standard Command    chassis power status
    Should Contain    ${ipmi.lower()}    is ${AC_PRE_POWER.lower()}
    ${boot_id}    ${stderr}    ${rc}=    BMC Execute Command    cat /proc/sys/kernel/random/boot_id
    Should Be Equal As Integers    ${rc}    0    msg=${stderr}
    ${boot_id}=    Strip String    ${boot_id}
    Should Match Regexp    ${boot_id}    ^[0-9a-f-]{36}$
    ${baseline}=    Evaluate
    ...    json.dumps(dict(target=$OPENBMC_HOST, original_power=$original_power, original_policy=$original_policy, boot_id_before=$boot_id))
    ...    modules=json
    OperatingSystem.Create File    ${OUTPUT DIR}${/}original-state.json    ${baseline}
    ${payload}=    Create Dictionary    PowerRestorePolicy=${AC_TEST_POLICY}
    Controller.Patch    /redfish/v1/Systems/${SYSTEM_ID}    body=&{payload}
    ...    valid_status_codes=[${HTTP_OK},${HTTP_NO_CONTENT}]
    ${system}=    Controller.Get    /redfish/v1/Systems/${SYSTEM_ID}
    Should Be Equal As Strings    ${system.dict}[PowerRestorePolicy]    ${AC_TEST_POLICY}
    Should Be Equal As Strings    ${system.dict}[PowerState]    ${AC_PRE_POWER}
    ${ipmi}=    Run IPMI Standard Command    chassis status
    ${ipmi_policy}=    Evaluate    {'AlwaysOn':'always-on', 'AlwaysOff':'always-off', 'LastState':'previous'}[$AC_TEST_POLICY]
    Should Match Regexp    ${ipmi}    (?im)^Power Restore Policy\\s*:\\s*${ipmi_policy}\\s*$
    Should Match Regexp    ${ipmi}    (?im)^System Power\\s*:\\s*${AC_PRE_POWER.lower()}\\s*$
    ${evidence}=    Evaluate
    ...    json.dumps(dict(target=$OPENBMC_HOST, original_power=$original_power, original_policy=$original_policy, boot_id_before=$boot_id, prepared_policy=$AC_TEST_POLICY, pre_ac_power=$AC_PRE_POWER, prepared_at=datetime.datetime.now().astimezone().isoformat(), phase='prepared_only', ac_removal_confirmed=False, ac_recovery_verified=False))
    ...    modules=json,datetime
    OperatingSystem.Create File    ${OUTPUT DIR}${/}pre-ac.json    ${evidence}
    Log To Console    PREPARED ONLY: ${OPENBMC_HOST}, policy=${AC_TEST_POLICY}, host=${AC_PRE_POWER}; AC-loss behavior is NOT yet tested.

Verify Recovery After Manual AC Restoration
    [Documentation]    Read only: validate saved pre-AC/offline evidence and operator confirmation,
    ...    changed BMC boot ID, retained policy and stable dual-interface power state.
    ...    Never send a host power command or modify policy during this test.
    [Tags]    PW-04    Manual_AC_Recovery
    IF    not ${MANUAL_AC_VERIFY_ENABLE}
        Skip    Explicit MANUAL_AC_VERIFY_ENABLE is required.
    END
    Should Be True    ${MANUAL_AC_RESTORE_CONFIRMED}
    Should Not Be Empty    ${OPERATOR_RECOVERY_OBSERVATION}
    ${text}=    OperatingSystem.Get File    ${PRE_AC_EVIDENCE}
    ${before}=    Evaluate    json.loads($text)    modules=json
    Should Be Equal As Strings    ${before}[target]    ${OPENBMC_HOST}
    Should Be Equal As Strings    ${before}[phase]    prepared_only
    ${text}=    OperatingSystem.Get File    ${AC_OFFLINE_EVIDENCE}
    ${offline}=    Evaluate    json.loads($text)    modules=json
    Should Be Equal As Strings    ${offline}[target]    ${OPENBMC_HOST}
    Should Be Equal As Strings    ${offline}[policy_prepared]    ${before}[prepared_policy]
    Should Be Equal As Strings    ${offline}[pre_ac_power]    ${before}[pre_ac_power]
    Should Be Equal As Strings    ${offline}[phase]    operator_reported_ac_removed_waiting_for_restore
    Should Not Be Empty    ${offline}[operator_confirmation]
    Should Be True    $offline['redfish_https_tcp_443']['reachable'] is False
    Should Be True    $offline['ssh_tcp_22']['reachable'] is False
    Should Be True    $offline['ipmi_lanplus']['rc'] != 0
    ${policy}=    Set Variable    ${before}[prepared_policy]
    Should Be True    $policy in ['AlwaysOn', 'AlwaysOff', 'LastState']
    Should Be True    $before['pre_ac_power'] in ['On', 'Off']
    ${expected_power}=    Evaluate
    ...    {'AlwaysOn':'On', 'AlwaysOff':'Off', 'LastState':$before['pre_ac_power']}[$policy]
    Controller.Login
    ${boot_id}    ${stderr}    ${rc}=    BMC Execute Command    cat /proc/sys/kernel/random/boot_id
    Should Be Equal As Integers    ${rc}    0    msg=${stderr}
    ${boot_id}=    Strip String    ${boot_id}
    Should Match Regexp    ${boot_id}    ^[0-9a-f-]{36}$
    Should Not Be Equal As Strings    ${boot_id}    ${before}[boot_id_before]
    Wait Until Keyword Succeeds    5 min    5 sec
    ...    Recovery State And Policy Should Match    ${policy}    ${expected_power}
    FOR    ${sample}    IN RANGE    12
        Sleep    5 sec
        Recovery State And Policy Should Match    ${policy}    ${expected_power}
    END
    ${evidence}=    Evaluate
    ...    json.dumps(dict(target=$OPENBMC_HOST, policy=$policy, pre_ac_power=$before['pre_ac_power'], expected_power=$expected_power, observed_power=$expected_power, boot_id_before=$before['boot_id_before'], boot_id_after=$boot_id, operator_ac_removal=$offline['operator_confirmation'], operator_ac_recovery=$OPERATOR_RECOVERY_OBSERVATION, verified_at=datetime.datetime.now().astimezone().isoformat(), stable_observation_seconds=60, pre_ac_evidence=$PRE_AC_EVIDENCE, ac_offline_evidence=$AC_OFFLINE_EVIDENCE, ac_recovery_verified=True))
    ...    modules=json,datetime
    OperatingSystem.Create File    ${OUTPUT DIR}${/}ac-recovery.json    ${evidence}
    Log To Console    AC RECOVERY VERIFIED: ${policy}, host=${expected_power}, boot ID changed; dual-interface state/policy stable for 60 sec.

*** Keywords ***
Recovery State And Policy Should Match
    [Arguments]    ${policy}    ${expected_power}
    ${system}=    Controller.Get    /redfish/v1/Systems/${SYSTEM_ID}
    Should Be Equal As Strings    ${system.dict}[PowerRestorePolicy]    ${policy}
    Should Be Equal As Strings    ${system.dict}[PowerState]    ${expected_power}
    ${ipmi}=    Run IPMI Standard Command    chassis status
    ${ipmi_policy}=    Evaluate    {'AlwaysOn':'always-on', 'AlwaysOff':'always-off', 'LastState':'previous'}[$policy]
    Should Match Regexp    ${ipmi}    (?im)^Power Restore Policy\\s*:\\s*${ipmi_policy}\\s*$
    Should Match Regexp    ${ipmi}    (?im)^System Power\\s*:\\s*${expected_power.lower()}\\s*$

Restore Policy If Preparation Failed
    ${saved}=    Get Variable Value    ${original_policy}    ${NONE}
    IF    '${TEST STATUS}' == 'FAIL' and $saved is not None
        ${payload}=    Create Dictionary    PowerRestorePolicy=${saved}
        Controller.Patch    /redfish/v1/Systems/${SYSTEM_ID}    body=&{payload}
        ...    valid_status_codes=[${HTTP_OK},${HTTP_NO_CONTENT}]
        ${system}=    Controller.Get    /redfish/v1/Systems/${SYSTEM_ID}
        Should Be Equal As Strings    ${system.dict}[PowerRestorePolicy]    ${saved}
    END

Close Manual AC Connections
    Controller.Logout
