*** Settings ***
Documentation    Read-only EN-01/02/03 checks and EN-04 capability inspection; no power/cap writes.
Resource    ast.resource
Library          Collections
Suite Setup      Energy Suite Setup
Suite Teardown   Energy Suite Teardown
Test Tags        AST2600_Acceptance    Energy    Read_Only

*** Variables ***
${ENERGY_SAMPLE_COUNT}    5
${ENERGY_SAMPLE_DELAY}    5 sec

*** Test Cases ***
Redfish Power And Current Sensor Values
    [Tags]    EN-01    EN_01
    ${sensors}=    Read Energy Sensors
    Save Energy JSON    redfish-energy-sensors.json    ${sensors}
    ${power}=    Create List
    ${current}=    Create List
    FOR    ${sensor}    IN    @{sensors}
        ${reading}=    Set Variable    ${sensor}[Reading]
        Should Be True    isinstance($reading, (int, float)) and not isinstance($reading, bool)
        ${valid_reading}=    Evaluate    math.isfinite(float($reading)) and float($reading) >= 0    modules=math
        Should Be True    ${valid_reading}
        IF    '${sensor}[ReadingType]' == 'Power'
            Should Be Equal As Strings    ${sensor}[ReadingUnits]    W
            Append To List    ${power}    ${reading}
        ELSE IF    '${sensor}[ReadingType]' == 'Current'
            Should Be Equal As Strings    ${sensor}[ReadingUnits]    A
            Append To List    ${current}    ${reading}
        END
    END
    Should Not Be Empty    ${power}
    Should Not Be Empty    ${current}
    IF    '${energy_original_power}' == 'On'
        Should Be True    max($power) > 0
        Should Be True    max($current) > 0
    END

IPMI PSU Power Current And Voltage Values
    [Tags]    EN-02    EN_02
    ${reading}=    Run IPMI Standard Command    sensor list
    OperatingSystem.Create File    ${OUTPUT DIR}${/}ipmi-sensors.txt    ${reading}
    ${psu_rows}=    Evaluate
    ...    [[part.strip() for part in line.split('|')] for line in $reading.splitlines() if 'PSU' in line.upper() and '|' in line]
    Save Energy JSON    ipmi-psu-sensors.json    ${psu_rows}
    FOR    ${unit}    IN    Watts    Amps    Volts
        ${valid}=    Create List
        FOR    ${row}    IN    @{psu_rows}
            IF    len($row) >= 4 and $row[2] == $unit and $row[3].lower() == 'ok'
                ${numeric}=    Evaluate    bool(re.fullmatch(r'[0-9]+(?:[.][0-9]+)?', $row[1]))    modules=re
                IF    ${numeric}
                    ${number}=    Convert To Number    ${row}[1]
                    Append To List    ${valid}    ${number}
                END
            END
        END
        Should Not Be Empty    ${valid}    msg=No usable PSU ${unit} reading.
        IF    '${energy_original_power}' == 'On'
            Should Be True    max($valid) > 0    msg=All PSU ${unit} readings are zero while the host is On.
        END
    END

DCMI Power Statistics Repeated Samples
    [Tags]    EN-03    EN_03
    ${samples}=    Create List
    FOR    ${index}    IN RANGE    ${ENERGY_SAMPLE_COUNT}
        ${reading}=    Run IPMI Standard Command    dcmi power reading
        OperatingSystem.Create File    ${OUTPUT DIR}${/}dcmi-sample-${index}.txt    ${reading}
        ${fields}=    Create Dictionary
        FOR    ${key}    ${label}    IN
        ...    instantaneous    Instantaneous power reading
        ...    minimum    Minimum during sampling period
        ...    maximum    Maximum during sampling period
        ...    average    Average power reading over sample period
            ${number}=    Evaluate
            ...    float(re.search($label + r' *: *([0-9]+(?:[.][0-9]+)?) +Watts', $reading).group(1))
            ...    modules=re
            Set To Dictionary    ${fields}    ${key}=${number}
        END
        ${period}=    Evaluate
        ...    int(re.search(r'(?:Statistics reporting time period|Sampling period) *: *([0-9]+) +Seconds', $reading).group(1))
        ...    modules=re
        ${sensors}=    Read Energy Sensors
        ${input_watts}=    Evaluate
        ...    sum(float(s['Reading']) for s in $sensors if s.get('ReadingType') == 'Power' and 'input' in (str(s.get('Id','')) + str(s.get('Name',''))).lower() and isinstance(s.get('Reading'), (int,float)))
        ${sample}=    Create Dictionary    index=${index}    dcmi=${fields}
        ...    period_seconds=${period}    redfish_psu_input_sum_watts=${input_watts}
        ...    sensors=${sensors}
        Append To List    ${samples}    ${sample}
        Save Energy JSON    dcmi-samples.json    ${samples}
        Should Be True    all(value >= 0 for value in $fields.values())
        Should Be True    $fields['minimum'] <= $fields['average'] <= $fields['maximum']
        Should Be True    ${period} > 0    msg=DCMI statistics period is zero; min/max/average have no reported observation window.
        Should Match Regexp    ${reading}    (?im)Power reading state is:\\s*activated\\s*$
        IF    '${energy_original_power}' == 'On' and ${input_watts} > 0
            Should Be True    $fields['instantaneous'] > 0
            ...    msg=DCMI reports 0 W while Redfish reports positive PSU input power.
        END
        Log To Console    DCMI sample ${index}: ${fields}; period=${period}s; Redfish PSU input sum=${input_watts}W.
        IF    ${index} < ${ENERGY_SAMPLE_COUNT} - 1
            Sleep    ${ENERGY_SAMPLE_DELAY}
        END
    END

Power Cap Read Only Capability Inspection
    [Documentation]    Record capabilities/configuration; PASS only means inspection ran, not cap enforcement verified.
    [Tags]    EN-04    Prerequisite    EN_04_Prerequisite_Only
    ${results}=    Create Dictionary
    FOR    ${command}    IN    dcmi discover    dcmi power get_limit    raw 0x2c 0x02 0xdc 0x01 0x00 0x00
        ${status}    ${value}=    Run Keyword And Ignore Error    Run IPMI Standard Command    ${command}
        ${result}=    Create Dictionary    keyword_status=${status}    output_or_error=${value}
        Set To Dictionary    ${results}    ${command}=${result}
    END
    FOR    ${command}    IN    sdr get PSU2_Input_Curre    sdr get PSU2_Output_Curr    sdr get PSU2_Input_Volta    sdr get PSU2_Output_Volt
        ${status}    ${value}=    Run Keyword And Ignore Error    Run IPMI Standard Command    ${command}
        ${result}=    Create Dictionary    keyword_status=${status}    output_or_error=${value}
        Set To Dictionary    ${results}    ${command}=${result}
    END
    ${power}=    Controller.Get    /redfish/v1/Chassis/${CHASSIS_ID}/Power    valid_status_codes=[200,404]
    Set To Dictionary    ${results}    redfish_power=${power.dict}
    Save Energy JSON    power-cap-readonly-capabilities.json    ${results}

*** Keywords ***
Energy Suite Setup
    Controller.Login
    ${system}=    Controller.Get    /redfish/v1/Systems/${SYSTEM_ID}
    Set Suite Variable    ${energy_original_power}    ${system.dict}[PowerState]
    Set Suite Variable    ${energy_original_policy}    ${system.dict}[PowerRestorePolicy]
    ${snapshot}=    Create Dictionary    target=${OPENBMC_HOST}
    ...    PowerState=${energy_original_power}    PowerRestorePolicy=${energy_original_policy}
    Save Energy JSON    initial-state.json    ${snapshot}
    Log To Console    Read-only energy checks: host=${energy_original_power}; policy=${energy_original_policy}.

Energy Suite Teardown
    TRY
        ${original}=    Get Variable Value    ${energy_original_power}    ${NONE}
        IF    $original is not None
            ${system}=    Controller.Get    /redfish/v1/Systems/${SYSTEM_ID}
            ${snapshot}=    Create Dictionary    PowerState=${system.dict}[PowerState]
            ...    PowerRestorePolicy=${system.dict}[PowerRestorePolicy]
            Save Energy JSON    final-state.json    ${snapshot}
            Should Be Equal As Strings    ${system.dict}[PowerState]    ${energy_original_power}
            Should Be Equal As Strings    ${system.dict}[PowerRestorePolicy]    ${energy_original_policy}
        END
    FINALLY
        Controller.Logout
    END

Read Energy Sensors
    ${collection}=    Controller.Get    /redfish/v1/Chassis/${CHASSIS_ID}/Sensors
    ${sensors}=    Create List
    FOR    ${member}    IN    @{collection.dict}[Members]
        ${response}=    Controller.Get    ${member}[@odata.id]
        ${sensor}=    Set Variable    ${response.dict}
        IF    $sensor.get('ReadingType') in ['Power', 'Current', 'Energy']
            Append To List    ${sensors}    ${sensor}
        END
    END
    RETURN    ${sensors}

Save Energy JSON
    [Arguments]    ${filename}    ${value}
    ${text}=    Evaluate    json.dumps($value, ensure_ascii=False, indent=2)    modules=json
    OperatingSystem.Create File    ${OUTPUT DIR}${/}${filename}    ${text}
