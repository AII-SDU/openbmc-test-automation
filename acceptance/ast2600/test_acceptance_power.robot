*** Settings ***
Documentation    Reversible AST2600 BMC power-management acceptance checks.

Resource    ast.resource

Suite Setup      Power Suite Setup
Suite Teardown   Power Suite Teardown

Test Tags        AST2600_Acceptance    Power

*** Variables ***
${RESTORE_ORIGINAL_POWER_STATE}    ${True}
${HOST_SETTLE_TIME}               60 sec


*** Test Cases ***
Remote Power On And Cross Interface Verification
    [Documentation]  Power on an initially-off host, verify Redfish and IPMI,
    ...              and let suite teardown restore the original state.
    [Tags]    PW-02    PW_02    State_Changing
    Should Be Equal As Strings  ${original_power_state}  Off
    ...  msg=PW-02 requires the host to be Off before the power-on transition.
    Redfish Power Operation  On
    Wait Until Keyword Succeeds  2 min  5 sec
    ...  Redfish Power State Should Be  On
    Wait Until Keyword Succeeds  2 min  5 sec
    ...  IPMI Power State Should Be  On

Graceful Shutdown And Cross Interface Verification
    [Documentation]  Request graceful shutdown and verify both interfaces report Off.
    [Tags]    PW-03    PW_03    State_Changing
    [Setup]  Ensure Host Is On
    [Teardown]  Restore Original Power State
    Redfish Power Operation  GracefulShutdown
    Wait Until Keyword Succeeds  3 min  5 sec  Both Power States Should Be  Off

Force Off And Cross Interface Verification
    [Documentation]  Force the powered-on host off and verify both interfaces.
    [Tags]    PW-03    PW_03    State_Changing
    [Setup]  Ensure Host Is On
    [Teardown]  Restore Original Power State
    Redfish Power Operation  ForceOff
    Wait Until Keyword Succeeds  2 min  5 sec  Both Power States Should Be  Off

Graceful Restart With Transition Evidence
    [Documentation]  Require reboot evidence and both interfaces to return On.
    [Tags]    PW-03    PW_03    State_Changing
    [Setup]  Ensure Host Is On
    [Teardown]  Restore Original Power State
    Verify Host Restart  GracefulRestart

Force Restart With Transition Evidence
    [Documentation]  Require force-restart evidence and both interfaces to return On.
    [Tags]    PW-03    PW_03    State_Changing
    [Setup]  Ensure Host Is On
    [Teardown]  Restore Original Power State
    Verify Host Restart  ForceRestart

Power Cycle With Transition Evidence
    [Documentation]  Require power-cycle evidence and both interfaces to return On.
    [Tags]    PW-03    PW_03    State_Changing
    [Setup]  Ensure Host Is On
    [Teardown]  Restore Original Power State
    Verify Host Restart  PowerCycle

Power Restore Policy Round Trip
    [Documentation]  Set all standard policies, cross-check IPMI and restore the saved policy.
    [Tags]    PW-04    PW_04    State_Changing
    [Teardown]  Restore Original Power Policy
    FOR  ${policy}  IN  AlwaysOn  LastState  AlwaysOff
        Set And Verify Power Policy  ${policy}
    END

Power Restore Policy Persists Across BMC Reboot
    [Documentation]  Verify LastState persistence using a changed Linux boot ID.
    ...              This is not an AC power-loss test; that requires an external PDU.
    [Tags]    PW-04    PW_04    State_Changing    BMC_Reboot
    [Teardown]  Run Keyword If    $BMC_REBOOT == "ON"    Restore Original Power Policy
    Require Switch    BMC_REBOOT
    Set And Verify Power Policy  LastState
    ${boot_id_before}=  Get BMC Boot ID
    Reboot Controller
    BMC Boot ID Should Have Changed    ${boot_id_before}
    Power Policy Should Be  LastState

Power Restore Behavior After AC Loss
    [Documentation]  Record the external power-control prerequisite separately.
    [Tags]    PW-04    PW_04    Requires_PDU
    Verify Fixture    PW-04


*** Keywords ***
Power Suite Setup
    [Documentation]  Authenticate and record the original host power state.
    Require Switch    MAINTENANCE    HOST_POWER
    Controller.Login
    ${original_power_state}=  Get Current Redfish Power State
    Set Suite Variable  ${original_power_state}
    Should Be True  $original_power_state in ['On', 'Off']
    ${system}=  Controller.Get  /redfish/v1/Systems/${SYSTEM_ID}
    ${original_power_policy}=  Set Variable  ${system.dict}[PowerRestorePolicy]
    Set Suite Variable  ${original_power_policy}
    Both Power States Should Be  ${original_power_state}
    Log To Console  Original host state: ${original_power_state}; policy: ${original_power_policy}
    OperatingSystem.Create File  ${OUTPUT DIR}${/}original-state.json
    ...  {"PowerState":"${original_power_state}","PowerRestorePolicy":"${original_power_policy}"}

Power Suite Teardown
    [Documentation]  Restore the original host power state and release the session.
    IF    $MAINTENANCE != "ON" or $HOST_POWER != "ON"
        RETURN
    END
    TRY
        IF  ${RESTORE_ORIGINAL_POWER_STATE}
            TRY
                Restore Original Power Policy
            FINALLY
                Restore Original Power State
            END
        ELSE
            Log To Console  Restoration disabled; host remains in the verified power state.
        END
    FINALLY
        Controller.Logout
    END

Get Current Redfish Power State
    [Documentation]  Return the host power state from Redfish.
    ${system}=  Controller.Get  /redfish/v1/Systems/${SYSTEM_ID}
    RETURN  ${system.dict}[PowerState]

Redfish Power State Should Be
    [Documentation]  Require the Redfish host power state to match the expected state.
    [Arguments]  ${expected_state}
    ${actual_state}=  Get Current Redfish Power State
    Should Be Equal As Strings  ${actual_state}  ${expected_state}

IPMI Power State Should Be
    [Documentation]  Require the IPMI chassis power state to match the expected state.
    [Arguments]  ${expected_state}
    ${actual_state}=  Run IPMI Standard Command  chassis power status
    Should Contain  ${actual_state.lower()}  ${expected_state.lower()}

Restore Original Power State
    [Documentation]  Restore and verify the host power state recorded by suite setup.
    ${current_state}=  Get Current Redfish Power State
    IF  '${original_power_state}' == 'Off' and '${current_state}' != 'Off'
        Redfish Power Operation  ForceOff
    ELSE IF  '${original_power_state}' == 'On' and '${current_state}' != 'On'
        Redfish Power Operation  On
    END
    Wait Until Keyword Succeeds  2 min  5 sec
    ...  Redfish Power State Should Be  ${original_power_state}
    Wait Until Keyword Succeeds  2 min  5 sec
    ...  IPMI Power State Should Be  ${original_power_state}
    Log To Console  PW-02 restored host power state: ${original_power_state}

Both Power States Should Be
    [Arguments]  ${expected_state}
    Redfish Power State Should Be  ${expected_state}
    IPMI Power State Should Be  ${expected_state}

Ensure Host Is On
    ${state}=  Get Current Redfish Power State
    IF  '${state}' != 'On'
        Redfish Power Operation  On
        Wait Until Keyword Succeeds  2 min  5 sec  Both Power States Should Be  On
    END
    Log To Console  Allowing ${HOST_SETTLE_TIME} for host startup before the next operation.
    Sleep  ${HOST_SETTLE_TIME}
    Both Power States Should Be  On

Verify Host Restart
    [Arguments]  ${reset_type}
    ${system}=  Controller.Get  /redfish/v1/Systems/${SYSTEM_ID}
    ${last_reset_before}=  Set Variable  ${system.dict}[LastResetTime]
    Set Test Variable  ${observed_non_on}  ${False}
    Redfish Power Operation  ${reset_type}
    Wait Until Keyword Succeeds  3 min  1 sec
    ...  Host Restart Should Have Evidence  ${last_reset_before}
    Wait Until Keyword Succeeds  3 min  5 sec  Both Power States Should Be  On
    FOR  ${sample}  IN RANGE  12
        Sleep  5 sec
        Both Power States Should Be  On
    END
    Log To Console  ${reset_type}: Off/transition then On verified; both interfaces remained On for 60 sec.

Host Restart Should Have Evidence
    [Arguments]  ${last_reset_before}
    ${system}=  Controller.Get  /redfish/v1/Systems/${SYSTEM_ID}
    ${state}=  Set Variable  ${system.dict}[PowerState]
    ${last_reset_after}=  Set Variable  ${system.dict}[LastResetTime]
    IF  '${state}' != 'On'
        Set Test Variable  ${observed_non_on}  ${True}
        Log To Console  Observed host transition: ${state}
    END
    ${ipmi}=  Run IPMI Standard Command  chassis power status
    IF  'is off' in $ipmi.lower()
        Set Test Variable  ${observed_non_on}  ${True}
        Log To Console  Observed host transition: IPMI Off
    END
    ${timestamp_changed}=  Evaluate  bool($last_reset_after) and $last_reset_after != $last_reset_before
    Should Be True  ${observed_non_on}
    ...  msg=No actual Off/transition state was observed; LastResetTime alone does not prove a restart.
    Should Be Equal As Strings  ${state}  On
    Should Contain  ${ipmi.lower()}  is on
    Log To Console  Reset evidence: non-On=${observed_non_on}; LastResetTime ${last_reset_before} -> ${last_reset_after}

Set And Verify Power Policy
    [Arguments]  ${policy}
    ${payload}=  Create Dictionary  PowerRestorePolicy=${policy}
    Controller.Patch  /redfish/v1/Systems/${SYSTEM_ID}  body=&{payload}
    ...  valid_status_codes=[${HTTP_OK},${HTTP_NO_CONTENT}]
    Power Policy Should Be  ${policy}

Power Policy Should Be
    [Arguments]  ${policy}
    ${system}=  Controller.Get  /redfish/v1/Systems/${SYSTEM_ID}
    Should Be Equal As Strings  ${system.dict}[PowerRestorePolicy]  ${policy}
    ${ipmi}=  Run IPMI Standard Command  chassis status
    ${expected}=  Evaluate  {'AlwaysOn':'always-on','AlwaysOff':'always-off','LastState':'previous'}[$policy]
    Should Match Regexp  ${ipmi}  (?im)^Power Restore Policy\\s*:\\s*${expected}\\s*$
    Log To Console  PowerRestorePolicy ${policy}: Redfish/IPMI agree.

Restore Original Power Policy
    ${saved}=  Get Variable Value  ${original_power_policy}  ${NONE}
    IF  $saved is not None
        Set And Verify Power Policy  ${saved}
        Log To Console  Restored original power policy: ${saved}
    END

Get BMC Boot ID
    ${stdout}  ${stderr}  ${rc}=  BMC Execute Command  cat /proc/sys/kernel/random/boot_id
    Should Be Equal As Integers  ${rc}  0  msg=${stderr}
    ${boot_id}=  Strip String  ${stdout}
    Should Match Regexp  ${boot_id}  ^[0-9a-f-]{36}$
    RETURN  ${boot_id}

BMC Boot ID Should Have Changed
    [Arguments]  ${before}
    ${after}=  Get BMC Boot ID
    Should Not Be Equal  ${after}  ${before}
    Log To Console  BMC boot ID changed: ${before} -> ${after}
