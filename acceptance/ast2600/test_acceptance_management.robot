*** Settings ***
Resource    ast.resource
Test Tags    AST2600_Acceptance    management
Test Teardown    Controller.Logout

*** Test Cases ***
EN-04 Reversible 350W Power Limit
    [Tags]    EN-04    WRITES
    Require Switch    WRITES
    Controller.Login
    Power Limit Round Trip

TH-02 Medium Fan Response And Auto Recovery
    [Tags]    TH-02    WRITES
    Require Switch    WRITES
    Controller.Login
    Fan Round Trip

NW-02 DHCP DNS And Hostname Round Trip
    [Tags]    NW-02    WRITES
    Require Switch    WRITES
    Controller.Login
    Network Round Trip

LG-02 Standard Temperature SEL Lifecycle
    [Tags]    LG-02    WRITES
    Require Switch    WRITES
    Controller.Login
    Event Lifecycle

SOL-03 Retry Count Round Trip
    [Tags]    SOL-03    WRITES
    Require Switch    WRITES
    Controller.Login
    Retry Round Trip

FFDC-03 Verify Diagnostic Archives And Cleanup
    [Tags]    FFDC-03    WRITES
    Require Switch    WRITES
    Controller.Login
    Diagnostic Archives

FFDC-04 Controlled Failure Captures Diagnostics
    [Tags]    FFDC-04    Read_Only
    Controller.Login
    Failure Probe


