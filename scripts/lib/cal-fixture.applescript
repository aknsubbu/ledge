on run argv
    set operation to item 1 of argv
    set fixtureName to item 2 of argv
    tell application "Calendar"
        set matches to calendars whose name is fixtureName
        if operation is "create" then
            if (count of matches) is not 0 then error "Fixture calendar already exists"
            set fixtureCalendar to make new calendar with properties {name:fixtureName}
            set begins to (current date) + 120
            try
                tell fixtureCalendar to make new event with properties {summary:(item 3 of argv), start date:begins, end date:(begins + 60)}
            on error messageText number errorNumber
                delete fixtureCalendar
                error messageText number errorNumber
            end try
            return (begins - (current date))
        else if operation is "delete" then
            if (count of matches) is 1 then delete item 1 of matches
            if (count of matches) is greater than 1 then error "Ambiguous fixture calendar name"
            if exists calendar fixtureName then error "Fixture calendar remains"
        else
            error "Unknown fixture operation"
        end if
    end tell
end run
