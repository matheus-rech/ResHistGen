/* Step 02: Combine matched addresses into a set of matched address groups */

options sysprintfont=("Courier New" 8) leftmargin=0.75in nocenter compress=no;

/* Specify study type, folder name, and data path here: */
%let studyType = CanReg;  /* Study type: cancer registry or cohort (CanReg|Cohort) */
%let folderName = DemoCanReg;  /* Folder name - used in path and PDF report output */
%let path=C:\Work\ResHist\&folderName.;

/* Program parameters */
%let matchedBy=SAS;  /* Use the address match done with SAS or MatchPro (SAS|MatchPro)? */
%let inMPCutoff=11.9;  /* MatchPro cutoff value - exclude if Total_Score < this value (default 11.9) */
    /* If you've run both SAS and MatchPro matches, you can use results from optional step 22
        to determine the best value to use for &inMPCutoff */

libname RHISTLIB "&path.\SAS_Data";
ods pdf file="&path.\SAS_Reports\02_GroupMatchedAddrs.pdf";

/* Get list of the matched addresses - SAS */
%if &matchedBy. = %quote(SAS) %then %do;
/* Get SAS true matches and keep just what we need */
data Addrs_Matches;
    set RHISTLIB.Matches_SAS;
    keep PersID f1AddrID f2AddrID LatLon_dist;
run;
%end;

/* Get list of the matched addresses - MatchPro */
%if &matchedBy. = %quote(MatchPro) %then %do;
/* Read MatchPro match results */
data MatchPro_Results;
    infile "&path.\MatchPro_Stuff\AddrMatch_Results.csv."
        delimiter=',' missover dsd lrecl=32727 firstobs=2;
    informat Match_Status $12.
        Total_Score best.
        File_1_ID $14.
        File_2_ID $14.
        Line_Number_1 best.
        Line_Number_2 best.
        File_1_LatLon $25.
        File_2_LatLon $25.;
    input Match_Status Total_Score File_1_ID File_2_ID
        Line_Number_1 Line_Number_2 File_1_LatLon File_2_LatLon;
run;
proc sort data=MatchPro_Results;
    by File_1_ID File_2_ID;
run;
/* Clean up and keep just what we need */
data Addrs_Matches;
    length PersID $8 f1AddrID f2AddrID $14;
    set MatchPro_Results;
    if Total_Score < &inMPCutoff. then delete;
    PersID = substr(File_1_ID,1,8);
    if (File_1_ID < File_2_ID) then do;
        f1AddrID = File_1_ID;
        f2AddrID = File_2_ID;
        end;
    else do; /* Switch the order so f1AddrID < f2AddrID */
        f1AddrID = File_2_ID;
        f2AddrID = File_1_ID;
        end;
    /* Calculate the geographic distance between matched pairs in meters */
    f1Lat = input(scan(File_1_LatLon,1,','),BEST.);
    f1Lon = input(scan(File_1_LatLon,2,','),BEST.);
    f2Lat = input(scan(File_2_LatLon,1,','),BEST.);
    f2Lon = input(scan(File_2_LatLon,2,','),BEST.);
    if (f1Lat ^= .) and (f1Lon ^= .) and (f2Lat ^= .) and (f2Lon ^= .) then
        LatLon_dist = geodist(f1Lat, f1Lon, f2Lat, f2Lon) * 1000; /* Distance in meters */
    format LatLon_dist 10.3;
    keep PersID f1AddrID f2AddrID LatLon_dist; /* Comment out for testing */
run;
%end;

/* Create matched address groups for common addresses */
proc sort data=Addrs_Matches; by PersID f1AddrID f2AddrID; run;
data MatchGroups;
    length PersID $8 AddrGrp 8 GrpDist_km 8 OutAddr1-OutAddr50 $14
        r1c1-r1c50 r2c1-r2c50 r3c1-r3c50 r4c1-r4c50 r5c1-r5c50
        r6c1-r6c50 r7c1-r7c50 r8c1-r8c50 r9c1-r9c50 r10c1-r10c50
        r11c1-r11c50 r12c1-r12c50 r13c1-r13c50 r14c1-r14c50 r15c1-r15c50
        r16c1-r16c50 r17c1-r17c50 r18c1-r18c50 r19c1-r19c50 r20c1-r20c50
        r21c1-r21c50 r22c1-r22c50 r23c1-r23c50 r24c1-r24c50 r25c1-r25c50
        r26c1-r26c50 r27c1-r27c50 r28c1-r28c50 r29c1-r29c50 r30c1-r30c50
        r31c1-r31c50 r32c1-r32c50 r33c1-r33c50 r34c1-r34c50 r35c1-r35c50
        r36c1-r36c50 r37c1-r37c50 r38c1-r38c50 r39c1-r39c50 r40c1-r40c50
        r41c1-r41c50 r42c1-r42c50 r43c1-r43c50 r44c1-r44c50 r45c1-r45c50
        r46c1-r46c50 r47c1-r47c50 r48c1-r48c50 r49c1-r49c50 r50c1-r50c50 $14;
    array OutAddr{50} OutAddr1-OutAddr50;
    array GrpDistRow{50} GrpDistRow1-GrpDistRow50;
    array Tbl{50,50} r1c1-r1c50 r2c1-r2c50 r3c1-r3c50 r4c1-r4c50 r5c1-r5c50
        r6c1-r6c50 r7c1-r7c50 r8c1-r8c50 r9c1-r9c50 r10c1-r10c50
        r11c1-r11c50 r12c1-r12c50 r13c1-r13c50 r14c1-r14c50 r15c1-r15c50
        r16c1-r16c50 r17c1-r17c50 r18c1-r18c50 r19c1-r19c50 r20c1-r20c50
        r21c1-r21c50 r22c1-r22c50 r23c1-r23c50 r24c1-r24c50 r25c1-r25c50
        r26c1-r26c50 r27c1-r27c50 r28c1-r28c50 r29c1-r29c50 r30c1-r30c50
        r31c1-r31c50 r32c1-r32c50 r33c1-r33c50 r34c1-r34c50 r35c1-r35c50
        r36c1-r36c50 r37c1-r37c50 r38c1-r38c50 r39c1-r39c50 r40c1-r40c50
        r41c1-r41c50 r42c1-r42c50 r43c1-r43c50 r44c1-r44c50 r45c1-r45c50
        r46c1-r46c50 r47c1-r47c50 r48c1-r48c50 r49c1-r49c50 r50c1-r50c50;
    retain r1c1-r1c50 r2c1-r2c50 r3c1-r3c50 r4c1-r4c50 r5c1-r5c50
        r6c1-r6c50 r7c1-r7c50 r8c1-r8c50 r9c1-r9c50 r10c1-r10c50
        r11c1-r11c50 r12c1-r12c50 r13c1-r13c50 r14c1-r14c50 r15c1-r15c50
        r16c1-r16c50 r17c1-r17c50 r18c1-r18c50 r19c1-r19c50 r20c1-r20c50
        r21c1-r21c50 r22c1-r22c50 r23c1-r23c50 r24c1-r24c50 r25c1-r25c50
        r26c1-r26c50 r27c1-r27c50 r28c1-r28c50 r29c1-r29c50 r30c1-r30c50
        r31c1-r31c50 r32c1-r32c50 r33c1-r33c50 r34c1-r34c50 r35c1-r35c50
        r36c1-r36c50 r37c1-r37c50 r38c1-r38c50 r39c1-r39c50 r40c1-r40c50
        r41c1-r41c50 r42c1-r42c50 r43c1-r43c50 r44c1-r44c50 r45c1-r45c50
        r46c1-r46c50 r47c1-r47c50 r48c1-r48c50 r49c1-r49c50 r50c1-r50c50 ''
        GrpDistRow1-GrpDistRow50 found_f1_r found_f2_r .;
    set Addrs_Matches;
    by PersID;
    /* Search for f1AddrID and f2AddrID in the Tbl array for this PersID */
    r=1; c=1;
    do while (Tbl(r,1) ^= '');
        c=1;
        do while (Tbl(r,c) ^= '');
            if Tbl(r,c) = f1AddrID then found_f1_r = r;
            if Tbl(r,c) = f2AddrID then found_f2_r = r;
            c+1;
            if c > 50 then putlog '### Exceeded column array limit, PersID=' PersID;
            end;
        r+1;
        if r > 50 then putlog '### Exceeded row array limit, PersID=' PersID;
        end;
    /* Update the Tbl array for this matched pair */
    if (found_f1_r = .) and (found_f2_r = .) then do; /* Did not find either address */
        /* Add f1AddrID and f2AddrID to a new row */
        Tbl(r,1) = f1AddrID;
        Tbl(r,2) = f2AddrID;
        if LatLon_dist ^= . then GrpDistRow(r) = max(GrpDistRow(r),LatLon_dist);
        end;
    else if (found_f1_r ^= .) and (found_f2_r = .) then do; /* Just found f1AddrID */
        /* Add f2AddrID to the same row as f1AddrID */
        /* Find the first empty column in row found_f1_r */
        c=1;
        do while (Tbl(found_f1_r,c) ^= '');
            c+1;
            end;
        /* Check for overwrite */
        if Tbl(found_f1_r,c) ^= '' then
            putlog '### Tbl array overwrite, PersID=' PersID ' row=' found_f1_r ' col=' c
                ' current_entry=' Tbl(found_f1_r,c) ' new_entry=' f2AddrID;
        /* Add the entry */
        Tbl(found_f1_r,c) = f2AddrID;
        if LatLon_dist ^= . then GrpDistRow(found_f1_r) = max(GrpDistRow(found_f1_r),LatLon_dist);
        end;
    else if (found_f1_r = .) and (found_f2_r ^= .) then do; /* Just found f2AddrID */
        /* Add f1AddrID to the same row as f2AddrID */
        /* Find the first empty column in row found_f2_r */
        c=1;
        do while (Tbl(found_f2_r,c) ^= '');
            c+1;
            end;
        /* Check for overwrite */
        if Tbl(found_f2_r,c) ^= '' then
            putlog '### Tbl array overwrite, PersID=' PersID ' row=' found_f2_r ' col=' c
                ' current_entry=' Tbl(found_f2_r,c) ' new_entry=' f1AddrID;
        /* Add the entry */
        Tbl(found_f2_r,c) = f1AddrID;
        if LatLon_dist ^= . then GrpDistRow(found_f2_r) = max(GrpDistRow(found_f2_r),LatLon_dist);
        end;
    /* Else, found both addresses - don't do anything */
    if last.PersID then do;
    /* Output a set of merged group records and clear the array for next PersID */
        r=1;
        do while (Tbl(r,1) ^= '');
            AddrGrp = r;
            if GrpDistRow(r) ^= . then GrpDist_km = GrpDistRow(r) / 1000;
            else GrpDist_km = .;
            do c=1 to 50;
                OutAddr(c) = Tbl(r,c);
                end;
            output;
            do c=1 to 50;
                Tbl(r,c)='';
                end;
            GrpDistRow(r) = .;
            r+1;
            if r > 50 then putlog '### Exceeded row array limit, PersID=' PersID;
            end;
        end;
    found_f1_r=.; found_f2_r=.; GrpDist_m=.;
    format GrpDist_km 8.2; /* Max distance between pairs of points in kilometers */
    label AddrGrp = 'Consolidated group sequence number by PersID';
    keep PersID AddrGrp GrpDist_km OutAddr1-OutAddr50;
run;


/* Keep a copy of the MatchGroups dataset */
options compress=yes;
data RHISTLIB.MatchGroups (label="Step 02: Groups of matched addresses");
    set MatchGroups;
run;
options compress=no;


/* Generate PDF report */
title1 "02_GroupMatchedAddrs";

title2 "Program parameters";
data temp_Parameters;
    length Parameter $25 Value $100;
    Parameter="studyType"; Value="&studyType."; output;
    Parameter="folderName"; Value="&folderName."; output;
    Parameter="matchedBy"; Value="&matchedBy."; output;
    Parameter="inMPCutoff"; Value="&inMPCutoff."; output;
run;
proc print data=temp_Parameters;
    id Parameter;
run;

title2 "Summary statistics by matched address group";
proc freq data=RHISTLIB.MatchGroups;
    table AddrGrp / missing;
run;
ods pdf STARTPAGE=NO;
proc means data=RHISTLIB.MatchGroups maxdec=2 N MIN MEAN P90 P99 MAX;
    var AddrGrp GrpDist_km;
run;
ods pdf STARTPAGE=YES;

title2 "Summary statistics by person";
proc summary data=RHISTLIB.MatchGroups noprint nway;
    class PersID;
    output out=Summ_PersID;
run;
data Summ_PersID2;
    set Summ_PersID;
    Num_AddrGroups = _FREQ_;
    drop _TYPE_ _FREQ_;
    label Num_AddrGroups = 'Number of address groups per person';
run;
proc freq data=Summ_PersID2;
    table Num_AddrGroups / missing;
run;


ods pdf close;
