*** Settings ***
Documentation    AST2600 BMC acceptance checks that do not intentionally change
...              persistent BMC or host state. These checks use the native
...              OpenBMC Test Automation resources and report format.

Resource    ast.resource
Library          Collections

Suite Setup      Controller.Login
Suite Teardown   Acceptance Suite Teardown

Test Tags        AST2600_Acceptance    Read_Only

*** Test Cases ***
REST Interface Authentication And Resource Access
    [Documentation]  Authenticate and read the Redfish root and platform resources.
    [Tags]    IF-01    REST    Interface
    Controller.Get  /redfish/v1/
    Controller.Get  /redfish/v1/Systems/${SYSTEM_ID}
    Controller.Get  /redfish/v1/Managers/${MANAGER_ID}
    Controller.Get  /redfish/v1/Chassis/${CHASSIS_ID}

SSH Interface Command Execution
    [Documentation]  Log in through SSH and execute a harmless command.
    [Tags]    IF-09    SSH    Interface
    ${stdout}  ${stderr}  ${rc}=  BMC Execute Command  uname -a
    Should Be Equal As Integers  ${rc}  0  msg=${stderr}
    Should Not Be Empty  ${stdout}

Remote Diagnostic File Transfer Via SCP
    [Documentation]  Download a diagnostic identity file from the BMC over SCP.
    [Tags]    IF-10    SSH    SCP    Interface    FFDC    Read_Only
    Secure SCP  /etc/os-release  ${OUTPUT DIR}${/}if10-os-release.txt
    OperatingSystem.File Should Exist  ${OUTPUT DIR}${/}if10-os-release.txt
    ${copied}=  OperatingSystem.Get File  ${OUTPUT DIR}${/}if10-os-release.txt
    Should Contain  ${copied}  OpenBMC

IPMI Interface Cipher 17 Access
    [Documentation]  Read management-controller and chassis information using LANPlus.
    [Tags]    IF-05    IPMI    Interface
    ${mc_info}=  Run IPMI Standard Command  mc info
    ${chassis}=  Run IPMI Standard Command  chassis status
    Should Not Be Empty  ${mc_info}
    Should Contain  ${chassis}  System Power

IPMI Channel 1 Authentication Capability
    [Documentation]  Read administrator authentication capabilities for IPMI channel 1.
    [Tags]    IF-08    IPMI    Interface    Channel_Authentication    Read_Only
    ${authcap}=  Run IPMI Standard Command  channel authcap 1 4
    Should Contain  ${authcap}  IPMI v2.0

IPMI Channel 2 Authentication Capability
    [Documentation]  Read administrator authentication capabilities for IPMI channel 2.
    [Tags]    IF-08    IPMI    Interface    Channel_Authentication    Read_Only
    Skip If    True    Channel 2 absent by SG2042 design
    ${authcap}=  Run IPMI Standard Command  channel authcap 2 4
    Should Contain  ${authcap}  IPMI v2.0

IPMI Sensor Read Access
    [Documentation]  Read the IPMI sensor inventory without changing it.
    [Tags]    IF-06    IPMI    Interface    Inventory    Read_Only
    ${sensors}=  Run IPMI Standard Command  sensor list
    Should Not Be Empty  ${sensors}

IPMI SDR Read Access
    [Documentation]  Read the IPMI SDR inventory without changing it.
    [Tags]    IF-06    IPMI    Interface    Inventory    Read_Only
    ${sdr}=  Run IPMI Standard Command  sdr list
    Should Not Be Empty  ${sdr}

IPMI SEL Read Access
    [Documentation]  Read IPMI SEL information without clearing it.
    [Tags]    IF-06    IPMI    Interface    Inventory    Read_Only
    ${sel}=  Run IPMI Standard Command  sel info
    Should Contain  ${sel}  SEL Information

IPMI FRU Read Access
    [Documentation]  Read the IPMI FRU inventory without changing it.
    [Tags]    IF-06    IPMI    Interface    Inventory    Read_Only
    ${fru}=  Run IPMI Standard Command  fru print
    Should Not Be Empty  ${fru}

Power State Remote Monitoring
    [Documentation]  Verify that host power state can be read through Redfish and IPMI.
    [Tags]    PW-01    Power    Monitor
    ${system}=  Controller.Get  /redfish/v1/Systems/${SYSTEM_ID}
    ${redfish_state}=  Set Variable  ${system.dict}[PowerState]
    Should Contain Any  ${redfish_state}  On  Off  PoweringOn  PoweringOff
    ${ipmi_state}=  Run IPMI Standard Command  chassis power status
    Should Contain  ${ipmi_state.lower()}  ${redfish_state.lower()}

Power And Energy Sensor Remote Monitoring
    [Documentation]  Require at least one Redfish sensor with a non-null power or energy reading.
    [Tags]    EN-01    Energy    Monitor    Redfish
    ${collection}=  Controller.Get  /redfish/v1/Chassis/${CHASSIS_ID}/Sensors
    ${valid_count}=  Set Variable  ${0}
    FOR  ${member}  IN  @{collection.dict}[Members]
        ${uri}=  Set Variable  ${member}[@odata.id]
        ${sensor_response}=  Controller.Get  ${uri}
        ${sensor}=  Set Variable  ${sensor_response.dict}
        ${name}=  Evaluate  str($sensor.get('Name', ''))
        ${identifier}=  Evaluate  str($sensor.get('Id', ''))
        ${reading_type}=  Evaluate  str($sensor.get('ReadingType', ''))
        ${reading_units}=  Evaluate  str($sensor.get('ReadingUnits', ''))
        ${sensor_text}=  Catenate
        ...  ${name}  ${identifier}  ${reading_type}  ${reading_units}
        ${is_energy}=  Run Keyword And Return Status
        ...  Should Match Regexp  ${sensor_text}  (?i).*(power|energy|watt|joule).*
        ${has_reading}=  Evaluate  $sensor.get('Reading') is not None
        IF  ${is_energy} and ${has_reading}
            ${valid_count}=  Evaluate  ${valid_count} + 1
        END
    END
    Should Be True  ${valid_count} > 0
    ...  msg=No Redfish power or energy sensor has a usable reading.

DCMI Power Reading
    [Documentation]  Require the standard DCMI current-power command to return
    ...              usable data and agree with an active Redfish power source.
    [Tags]    EN-03    Energy    Monitor    DCMI
    ${reading}=  Run IPMI Standard Command  dcmi power reading
    Should Contain  ${reading}  Instantaneous power reading
    ${instantaneous_line}=  Get Lines Containing String
    ...  ${reading}  Instantaneous power reading
    Should Not Be Empty  ${instantaneous_line}
    ${instantaneous_value}=  Fetch From Right  ${instantaneous_line}  :
    ${instantaneous_value}=  Fetch From Left  ${instantaneous_value}  Watts
    ${dcmi_watts}=  Convert To Number  ${instantaneous_value.strip()}

    ${system}=  Controller.Get  /redfish/v1/Systems/${SYSTEM_ID}
    IF  '${system.dict}[PowerState]' == 'On'
        ${collection}=  Controller.Get  /redfish/v1/Chassis/${CHASSIS_ID}/Sensors
        ${max_input_watts}=  Set Variable  ${0}
        FOR  ${member}  IN  @{collection.dict}[Members]
            ${uri}=  Set Variable  ${member}[@odata.id]
            ${is_input_power}=  Run Keyword And Return Status
            ...  Should Match Regexp  ${uri}  (?i).*power_.*input_power.*
            IF  ${is_input_power}
                ${sensor_response}=  Controller.Get  ${uri}
                ${sensor_watts}=  Set Variable  ${sensor_response.dict}[Reading]
                IF  $sensor_watts is not None
                    ${max_input_watts}=  Evaluate
                    ...  max(float($max_input_watts), float($sensor_watts))
                END
            END
        END
        IF  ${max_input_watts} > 0
            Should Be True  ${dcmi_watts} > 0
            ...  msg=DCMI reports 0 W while Redfish reports ${max_input_watts} W input power.
        END
    END

Thermal Remote Monitoring
    [Documentation]  Require non-null temperature and fan readings through Redfish.
    [Tags]    TH-01    Thermal    Monitor
    ${thermal}=  Controller.Get  /redfish/v1/Chassis/${CHASSIS_ID}/Thermal
    Should Not Be Empty  ${thermal.dict}[Temperatures]
    Should Not Be Empty  ${thermal.dict}[Fans]
    FOR  ${temperature}  IN  @{thermal.dict}[Temperatures]
        Should Not Be Equal  ${temperature}[ReadingCelsius]  ${NONE}
    END
    FOR  ${fan}  IN  @{thermal.dict}[Fans]
        Should Not Be Equal  ${fan}[Reading]  ${NONE}
    END

Network Remote Monitoring
    [Documentation]  Enumerate Redfish network interfaces and require an addressed eth0.
    [Tags]    NW-01    Network    Monitor
    ${interfaces}=  Controller.Get  /redfish/v1/Managers/${MANAGER_ID}/EthernetInterfaces
    Should Be True  ${interfaces.dict}[Members@odata.count] > 0
    ${eth0}=  Controller.Get  /redfish/v1/Managers/${MANAGER_ID}/EthernetInterfaces/eth0
    Should Not Be Empty  ${eth0.dict}[MACAddress]
    Should Not Be Empty  ${eth0.dict}[IPv4Addresses]

Boot Source Override Capability Monitoring
    [Documentation]  Read the remote boot-source override capability without changing it.
    [Tags]    BT-01    Boot_Source    Monitor
    ${system}=  Controller.Get  /redfish/v1/Systems/${SYSTEM_ID}
    Dictionary Should Contain Key  ${system.dict}  Boot
    ${boot}=  Set Variable  ${system.dict}[Boot]
    Dictionary Should Contain Key  ${boot}  BootSourceOverrideEnabled
    Dictionary Should Contain Key  ${boot}  BootSourceOverrideTarget
    Dictionary Should Contain Key  ${boot}  BootSourceOverrideTarget@Redfish.AllowableValues
    ${allowed}=  Set Variable  ${boot}[BootSourceOverrideTarget@Redfish.AllowableValues]
    List Should Contain Value  ${allowed}  Pxe
    ${local}=    Create List    Hdd    Usb    SDCard    UefiTarget
    ${available}=    Intersect Lists    ${allowed}    ${local}
    Should Not Be Empty    ${available}
    ${ipmi_boot}=  Run IPMI Standard Command  chassis bootparam get 5
    Should Contain  ${ipmi_boot}  Boot Flags

Event Log Remote Monitoring
    [Documentation]  Read event logs through both Redfish and IPMI without clearing them.
    [Tags]    LG-01    Log    Monitor
    ${entries}=  Controller.Get
    ...  /redfish/v1/Systems/${SYSTEM_ID}/LogServices/EventLog/Entries
    Dictionary Should Contain Key  ${entries.dict}  Members
    ${sel_info}=  Run IPMI Standard Command  sel info
    ${sel_entries}=  Run IPMI Standard Command  sel elist
    Should Contain  ${sel_info}  SEL Information
    IF    ${entries.dict}[Members@odata.count] == 0
        Should Match Regexp    ${sel_info}    Entries +: +0\\b
        Should Be Empty    ${sel_entries}
    ELSE
        Should Not Be Empty    ${sel_entries}
    END

SOL Configuration Monitoring
    [Documentation]  Read the SOL configuration and validate that SOL is enabled.
    [Tags]    SOL-01    SOL    Debug
    ${sol_info}=  Run IPMI Standard Command  sol info 1
    Should Contain  ${sol_info}  Enabled
    Should Contain  ${sol_info}  true

SOL Session Activation And Clean Deactivation
    [Documentation]  Open an IPMI SOL session and close it without changing host power.
    [Tags]    SOL-01    SOL    Debug    Session
    Require Switch    SOL_SESSION
    Record Console    monitor

FFDC Basic Diagnostic Command Collection
    [Documentation]  Exercise SSH-based collection of diagnostics available to the test account.
    [Tags]    FFDC-01    FFDC    Debug
    ${os_release}  ${stderr}  ${rc}=  BMC Execute Command  cat /etc/os-release
    Should Be Equal As Integers  ${rc}  0  msg=${stderr}
    Should Contain  ${os_release}  OpenBMC
    ${kernel}  ${stderr}  ${rc}=  BMC Execute Command  dmesg | tail -n 20
    Should Be Equal As Integers  ${rc}  0  msg=${stderr}
    Should Not Be Empty  ${kernel}
    ${services}  ${stderr}  ${rc}=  BMC Execute Command  systemctl --failed --no-legend
    Should Be Equal As Integers  ${rc}  0  msg=${stderr}

FFDC System Journal Collection
    [Documentation]  Require the acceptance account to collect the BMC system journal.
    [Tags]    FFDC-02    FFDC    Debug    Security
    ${journal}  ${stderr}  ${rc}=  BMC Execute Command  journalctl -n 20 --no-pager
    Should Be Equal As Integers  ${rc}  0  msg=${stderr}
    Should Not Be Empty  ${journal}


*** Keywords ***
Acceptance Suite Teardown
    Controller.Logout
