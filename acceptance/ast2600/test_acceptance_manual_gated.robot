*** Settings ***
Resource    ast.resource
Test Tags    AST2600_Acceptance    manual_gated
Test Teardown    Controller.Logout

*** Test Cases ***
TH-03 Verify Controlled Fan Fault And Recovery
    [Tags]    TH-03    MAINTENANCE    FAULT_FIXTURE
    Require Switch    MAINTENANCE    FAULT_FIXTURE
    Controller.Login
    Verify Fixture    TH-03

NW-03 Verify Out Of Band Network Recovery
    [Tags]    NW-03    MAINTENANCE    NETWORK_FIXTURE
    Require Switch    MAINTENANCE    NETWORK_FIXTURE
    Controller.Login
    Verify Fixture    NW-03

BT-02 Confirm Physical SD Boot
    [Tags]    BT-02    MAINTENANCE    SD_BOOT
    Require Switch    MAINTENANCE    SD_BOOT
    Controller.Login
    Verify Fixture    BT-02

BT-03 Confirm PXE Boot
    [Tags]    BT-03    MAINTENANCE    PXE_BOOT
    Require Switch    MAINTENANCE    PXE_BOOT
    Controller.Login
    Verify Fixture    BT-03

PW-04 Confirm AC Loss Round
    [Tags]    PW-04    MAINTENANCE    AC_WINDOW
    Require Switch    MAINTENANCE    AC_WINDOW
    Controller.Login
    Verify Fixture    PW-04


