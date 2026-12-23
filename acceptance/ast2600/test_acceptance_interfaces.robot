*** Settings ***
Resource    ast.resource
Test Tags    AST2600_Acceptance    interfaces
Test Teardown    Controller.Logout

*** Test Cases ***
IF-02 Reject Missing Empty Invalid And Revoked Authentication
    [Tags]    IF-02    Read_Only
    Controller.Login
    Check Rejections

IF-02 Dedicated Account Single Rejection
    [Tags]    IF-02    NEGATIVE_ONCE
    Require Switch    NEGATIVE_ONCE
    Controller.Login
    Check Dedicated Rejection

IF-03 Eleven HTTP Security Headers
    [Tags]    IF-03    Read_Only
    Controller.Login
    Security Headers

IF-04 Cross Interface Boot Override Round Trip
    [Tags]    IF-04    WRITES
    Require Switch    WRITES
    Controller.Login
    Boot Round Trip

IF-07 Device Identity And Controller Readiness
    [Tags]    IF-07    Read_Only
    Controller.Login
    Controller Identity


