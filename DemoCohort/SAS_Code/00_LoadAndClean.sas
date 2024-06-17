/* Step 00: Load address and patient/participant data and clean up as needed */
/* Assumes there are two address files (one from LexisNexis and one from
    the cancer registry or cohort study) and one file with patient/participant info */

options sysprintfont=("Courier New" 8) leftmargin=0.75in nocenter compress=no;

/* Specify study type, folder name, and data path here: */
%let studyType = Cohort;  /* Study type: cancer registry or cohort (CanReg|Cohort) */
%let folderName = DemoCohort;  /* Folder name - used in path and PDF report titles */
%let path=C:\Work\ResHist\&folderName.;

/* Program parameters */
%let eventAddrBefMos = 3;   /* Months to subtract from event address dates (default=3) */
%let eventAddrAftMos = 3;   /* Months to add to event addresses dates (default=3) */
    /* Since event address records have just a single date, we assign a date range
        by setting the FromDate to the first day of the month based on the &eventAddrBefMos parameter
        and setting the ToDate to the last day of the month based on the &eventAddrAftMos parameter */
%let testSubset=False;   /* Create datasets with a subset of records for testing (True|False)? */
%let subsetCond=substr(PersID,1,4)='C000';   /* Condition to use if testSubset=True */
%let geoLvlMax = 3;   /* Maximum geocoding precision level for for setting address priorities */

/* Input file names: */
%let inPersons=DemoCohort_CohortParticpData.csv;
%let inAddrsLN=DemoCohort_LNAddressData.csv;
%let inAddrsEvent=DemoCohort_CohortAddressData.csv;

libname RHISTLIB "&path.\SAS_Data";
ods pdf file="&path.\SAS_Reports\00_LoadAndClean.pdf";

/* Read person data (cancer patient data or cohort participant data) */
data InPersons;
    infile "&path.\Input_Files\&inPersons."
        delimiter=',' missover dsd lrecl=32727 firstobs=2;
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    informat person_id $8.
        vital_status best.
        date_of_diagnosis $10.
        date_of_last_contact $10.
        birth_date $10.
        sequence_number best.;
    input person_id vital_status date_of_diagnosis
        date_of_last_contact birth_date sequence_number;
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
    informat person_id $8.
        term_status $8.
        date_of_baseline $10.
        date_of_last_contact $10.
        birth_date $10.
        date_of_followup1 $10.
        date_of_followup2 $10.;
    input person_id term_status date_of_baseline
        date_of_last_contact birth_date date_of_followup1 date_of_followup2;
    %end; /* Cohort participant data */
run;
/* Read LexisNexis address data */
data InAddrsLN;
    infile "&path.\Input_Files\&inAddrsLN."
        delimiter=',' missover dsd lrecl=32727 firstobs=2;
    informat person_id $8.
        addr_street $50.
        addr_city $50.
        addr_st $2.
        addr_zip $10.
        lat best.
        lon best.
        geo_accuracy $20.
        addr_dt_first_seen $6. /* YYYYMM */
        addr_dt_last_seen $6. /* YYYYMM */;
    input person_id addr_street addr_city addr_st addr_zip
        lat lon geo_accuracy addr_dt_first_seen addr_dt_last_seen;
run;
/* Read study event address data */
data InAddrsEvent;
    infile "&path.\Input_Files\&inAddrsEvent."
        delimiter=',' missover dsd lrecl=32727 firstobs=2;
    informat person_id $8.
        type $9.
        addr_street $50.
        addr_city $50.
        addr_st $2.
        addr_zip $10.
        lat best.
        lon best.
        geo_accuracy $20.
        addr_date $10. /* YYYY-MM-DD */
        sequence_number best32.; /* Optional field for cancer patient addresses */
    input person_id type addr_street addr_city addr_st addr_zip
        lat lon geo_accuracy addr_date sequence_number;
run;


/* Macro to set the GeocodeLevel variable based on the Geo_Accuracy values in the input files. */
/* Currently supports two types of geocoding accuracy values:
      &geoType = MatchLocator: Esri-style Match Locator
      &geoType = QualityCode: cancer registry GIS Quality Code
   The first character of the GeocodeLevel text string is set to a single digit with lower values
   indicating better quality geocodes.  In later processing, we identify "good quality" geocodes
   by comparing this initial digit with a &GeoLvlMax. parameter that indicates the maximum acceptable
   geocoding quality level. */
/* Can be modified as needed to handle other types of geocoding accuracy information. */
%MACRO SetGeoLevel(geoType=);
    %if &geoType. = %quote(MatchLocator) %then %do; /* Esri-style Match Locator */
    select (Geo_Accuracy);
        when ('PointAddress')  GeocodeLevel='1:PointAddr';
        when ('StreetAddress') GeocodeLevel='3:StreetAddr';
        when ('PostalExt')     GeocodeLevel='5:9digitZIP';
        when ('StreetName')    GeocodeLevel='5:StreetName';
        when ('Postal')        GeocodeLevel='7:5digitZIP';
        when ('AdminPlaces')   GeocodeLevel='8:CityName';
        when ('')              GeocodeLevel='9:GIS_qual_miss';
        otherwise GeocodeLevel=cats('9:',Geo_Accuracy);
        end; /* Select */
    %end; /* Match Locator */
    %if &geoType. = %quote(QualityCode) %then %do; /* GIS Quality Code */
    select (Geo_Accuracy);
        when ('00','01','02') GeocodeLevel='1:PointAddr';
        when ('03') GeocodeLevel='3:StreetAddr';
        when ('04') GeocodeLevel='4:Intersect';
        when ('05') GeocodeLevel='5:StreetName';
        when ('06') GeocodeLevel='5:9digitZIP';
        when ('07') GeocodeLevel='6:7digitZIP';
        when ('08') GeocodeLevel='6:Manual';
        when ('09','10') GeocodeLevel='7:5digitZIP';
        when ('11') GeocodeLevel='8:CityName';
        when ('') GeocodeLevel='9:GIS_qual_miss';
        otherwise GeocodeLevel=cats('9:GIS_qual_',Geo_Accuracy);
        end; /* Select */
    %end; /* GIS Quality Code */
%MEND SetGeoLevel;

/* Macro to convert a date text variable to a SAS date value and set missing value flags. */
/* If the date is in one of the following delimited formats:
        MM/DD/YYYY, YYYY.MM.DD, or YYYY-MM-DD,
    missing values for components of the date can be coded as '99', '9999', or null strings.
    If the length of the date variable is 4, we assume it is YYYY format with missing MM and DD.
    If the length of the date variable is 6, we assume it is YYYYMM format with missing DD.
    A missing month and day is imputed as July 1st.  A missing day is imputed as the 15th.
    The date can be in any other format supported by the SAS ANYDTDTE informat but
    missing values cannot be coded for date components. */
/* Can be modified as needed to handle other types of date formats in the input files. */
%MACRO ConvertDate(dateInVar=,dateOutVar=);
    &dateInVar._orig = &dateInVar.;
    /* Handle delimited formats with possible missing values */
    if index(&dateInVar.,'/') > 0 then do; /* MM/DD/YYYY format */
        if scan(&dateInVar.,3,'/','M') in ('9999','99','') then do; /* Year is missing */
            &dateInVar. = '';
            &dateOutVar._miss = 'MMDDYYYY';
            end;
        else if scan(&dateInVar.,1,'/','M') in ('99','') then do; /* Month is missing */
            /* Impute as July 1 */
            &dateInVar. = cats('07/01/',scan(&dateInVar.,3,'/','M'));
            &dateOutVar._miss = 'MMDD';
            end;
        else if scan(&dateInVar.,2,'/','M') in ('99','') then do; /* Day is missing */
            /* Impute as the 15th of the month */
            &dateInVar. = cats(scan(&dateInVar.,1,'/','M'),'/15/',scan(&dateInVar.,3,'/','M'));
            &dateOutVar._miss = 'DD';
            end;
        if &dateInVar. = '' then &dateOutVar. = .;
        else &dateOutVar. = input(&dateInVar.,MMDDYY10.);
        end; /* MM/DD/YYYY format */
    else if indexc(&dateInVar.,'-.') > 0 then do; /* YYYY-MM-DD or YYYY.MM.DD format */
        if scan(&dateInVar.,1,'-.','M') in ('9999','99','') then do; /* Year is missing */
            &dateInVar. = '';
            &dateOutVar._miss = 'YYYYMMDD';
            end;
        else if scan(&dateInVar.,2,'-.','M') in ('99','') then do; /* Month is missing */
            /* Impute as July 1 */
            &dateInVar. = cats(scan(&dateInVar.,1,'-.','M'),'-07-01');
            &dateOutVar._miss = 'MMDD';
            end;
        else if scan(&dateInVar.,3,'-.','M') in ('99','') then do; /* Day is missing */
            /* Impute as the 15th of the month */
            &dateInVar. = cats(scan(&dateInVar.,1,'-.','M'),'-',scan(&dateInVar.,2,'-.','M'),'-15');
            &dateOutVar._miss = 'DD';
            end;
        if &dateInVar. = '' then &dateOutVar. = .;
        else &dateOutVar. = input(&dateInVar.,YYMMDD10.);
        end; /* YYYY-MM-DD or YYYY.MM.DD format */
    /* Handle non-delimited date formats supported by the ANYDTDTE. informat */
    else do;
        if length(&dateInVar.) = 4 then do; /* Assume YYYY with missing MM and DD */
            &dateInVar. = cats(&dateInVar.,'0701'); /* Impute as July 1 */
            &dateOutVar._miss = 'MMDD';
            end;
        if length(&dateInVar.) = 6 then do; /* Assume YYYYMM with missing DD */
            &dateInVar. = cats(&dateInVar.,'15'); /* Impute as the 15th */
            &dateOutVar._miss = 'DD';
            end;
        if &dateInVar. = '' then &dateOutVar. = .;
        else &dateOutVar. = input(&dateInVar.,ANYDTDTE.);
        end; /* Non-delimited date formats */
%MEND ConvertDate;

/* Create 5-digit and 3-digit ZIP code lookup tables */
/* For 5-digit ZIP codes: generate a list of associated cities and states */
data ZIP5_lookup;
    length ZIP5text $5 ZIP3text $3 ZipStAbbr $2 ZipPOCity $35 ZipCityList $600;
    set sashelp.zipcode end=inEnd;
    ZIP5text = put(ZIP,Z5.);
    ZIP3text = substr(ZIP5text,1,3);
    ZipStAbbr = STATECODE;
    ZipPOCity = upcase(CITY); /* Primary post office city */
    ZipCityList = catx('||',CITY,ALIAS_CITY,ALIAS_CITYN);
    output;
    if inEnd then do; /* Add missing ZIP codes */
        ZIP5text='96799'; ZIP3text='967'; ZipStAbbr='AS'; ZipCityList='Pago Pago'; output;
        end;
    keep ZIP5text ZIP3text ZipStAbbr ZipPOCity ZipCityList;
run;
/* For 3-digit ZIP codes: generate a list of associated states */
proc sort data=ZIP5_lookup; by ZIP3text ZipStAbbr; run;
data ZIP3_lookup;
    length ZIP3text $3 ZipStateList $100;
    retain ZipStateList '';
    set ZIP5_lookup;
    by ZIP3text ZipStAbbr;
    if first.ZipStAbbr then ZipStateList = catx(',',ZipStateList,ZipStAbbr);
    if last.ZIP3text then do;
        output;
        ZipStateList = '';
        end;
    keep ZIP3text ZipStateList;
run;
/* For cities and states, generate a list of associated 5-digit ZIP codes */
proc sort data=ZIP5_lookup; by ZipStAbbr ZipPOCity; run;
data ZIP5_lookupCitySt;
    length ZipStAbbr $2 ZipPOCity $35 CityStZIPList $500;
    retain CityStZIPList '';
    set ZIP5_lookup;
    by ZipStAbbr ZipPOCity;
    CityStZIPList = catx(',',CityStZIPList,ZIP5text);
    if last.ZipPOCity then do;
        output;
        CityStZIPList = '';
        end;
    keep ZipStAbbr ZipPOCity CityStZIPList;
    rename ZipStAbbr=AddrSt
        ZipPOCity=AddrCity;
run;

/* Macro to run validity checks on AddrStreet and AddrCity values */
%MACRO CheckAddrStreetCity(addrSource=); /* addrSource parameter either LN or Event */
data _null_;
    set InAddrs&addrSource.2;
    checkAlphas = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    checkDigits = '0123456789';
    if verify(AddrStreet,checkAlphas,checkDigits," ./-'#") > 0 then
        putlog "### Invalid character in AddrStreet, AddrID: " AddrID "AddrStreet: " AddrStreet;
    if anydigit(AddrCity) > 0 then
        putlog "### AddrCity contains numeric digits, AddrID: " AddrID "AddrCity: " AddrCity;
run;
%MEND CheckAddrStreetCity;

/* Macro to run validity check on AddrZIP values and create a review spreadsheet with any errors */
%MACRO CheckAddrZIP(addrSource=); /* addrSource parameter either LN or Event */
/* Merge the 3-digit ZIP code lookup table and check ZIP code validity for the state */
proc sort data=InAddrs&addrSource.2; by ZIP3text; run;
proc sort data=ZIP3_lookup; by ZIP3text; run;
data temp_ZIPQC_Addrs&addrSource.;
    merge InAddrs&addrSource.2 (in=inAddr /* obs=100 */)
        ZIP3_lookup (in=inZIP);
    by ZIP3text;
    if inAddr;
    if (inZIP) and (index(ZipStateList,AddrSt) = 0) then do;
        putlog "### State not valid for ZIP code, AddrID: " AddrID "ZIP code: " AddrZIP;
        putlog "    Address state: " AddrSt;
        putlog "    Valid ZIP code states: " ZipStateList;
        ZIP5text = substr(AddrZIP,1,5);
        output;
        end;
    else if lengthn(AddrZIP) not in(0,5,10) then do;
        putlog "### AddrZIP not 0, 5 or 10 characters, AddrID: " AddrID "AddrZIP: " AddrZIP;
        ZIP5text = substr(AddrZIP,1,5);
        output;
        end;
    keep AddrID AddrStreet AddrCity AddrSt AddrZIP ZipStateList;
    rename ZipStateList = ZIP3StateList;
run;
/* Get the number of obs in the temp_ZIPQC_Addrs dataset */
%let dsid=%sysfunc(open(temp_ZIPQC_Addrs&addrSource.));
%let QC_Obs=%sysfunc(attrn(&dsid,nlobs));
%let dsid=%sysfunc(close(&dsid));
%put QC_Obs= &QC_Obs. ;
/* If there are any observations, add lookup info and export to Excel for review */
%if &QC_Obs. ^= %quote(0) %then %do;
options nonotes; /* Turn off note messages */
/* For invalid ZIP/state combos, lookup the ZIP code's city and state */
proc sort data=temp_ZIPQC_Addrs&addrSource.; by AddrZIP; run;
proc sort data=ZIP5_lookup; by ZIP5text; run;
data temp_ZIPQC_Addrs&addrSource.2;
    merge temp_ZIPQC_Addrs&addrSource. (in=inAddr)
        ZIP5_lookup (in=inZIP keep=ZIP5text ZipStAbbr ZipCityList
            rename=(ZIP5text=AddrZIP));
    by AddrZIP;
    if inAddr;
    if not inZIP then do;
        ZipStAbbr='**'; ZipCityList='** ZIP5 not found **';
        end;
    rename ZipStAbbr=ZIP5StAbbr
        ZipCityList=ZIP5CityList;
run;
/* For invalid ZIP/state combos, lookup the city and state's ZIP code */
proc sort data=temp_ZIPQC_Addrs&addrSource.2; by AddrSt AddrCity; run;
proc sort data=ZIP5_lookupCitySt; by AddrSt AddrCity; run;
data temp_ZIPQC_Addrs&addrSource.3;
    merge temp_ZIPQC_Addrs&addrSource.2 (in=inAddr)
        ZIP5_lookupCitySt (in=inZIP);
    by AddrSt AddrCity;
    if inAddr;
    if not inZIP then CityStZIPList='** city/state not found **';
run;
proc sort data=temp_ZIPQC_Addrs&addrSource.3; by AddrZIP; run;
proc export DATA=temp_ZIPQC_Addrs&addrSource.3
            OUTFILE="&path.\SAS_Data\temp_ZIPQC_Addrs&addrSource..xlsx"
            DBMS=XLSX REPLACE;
     SHEET="ZIPQC";
run;
data _null_; /* Delete the Excel "bak" file if it has been created */
    fname = 'todelete';
    rc = filename(fname, "&path.\SAS_Data\temp_ZIPQC_Addrs&addrSource..xlsx.bak");
    rc = fdelete(fname);
    rc = filename(fname);
run;
%put temp_ZIPQC_Addrs&addrSource..xlsx Excel review file created ;
options notes; /* Turn on note messages */
%end; /* %if there are obs in the temp_ZIPQC_Addrs dataset */
%MEND CheckAddrZIP;


/* Clean up person data and keep just what we need */
data InPersons2;
    length PersID $8 Status $8
        /* "Base" variables derived from:
            date_of_baseline for cohort study participants
            date_of_diagnosis for cancer registry patients */
        DateBase 8 DateBase_miss $8 BaseYear AgeBase 8
        DateLstCntct 8 DateLstCntct_miss $8
        DeathDate 8 DeathDate_miss $8
        BirthDate 8 BirthDate_miss $8;
    set InPersons;
    if length(person_id) > 8 then
        putlog "### Warning person_id length greater than 8 for person:" person_id;
    PersID = substr(person_id,1,8);
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
        %ConvertDate(dateInVar=date_of_diagnosis,dateOutVar=DateBase); %end;
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
        %ConvertDate(dateInVar=date_of_baseline,dateOutVar=DateBase); %end;
    %ConvertDate(dateInVar=date_of_last_contact,dateOutVar=DateLstCntct);
    %ConvertDate(dateInVar=birth_date,dateOutVar=BirthDate);
    BaseYear = year(DateBase);
    if BirthDate ^= . then AgeBase = int(YRDIF(BirthDate,DateBase,"AGE"));
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
        if vital_status = 0 then Status = 'Died';
        else Status = '';
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
        Status = term_status;
    %end; /* Cohort participant data */
    if Status = 'Died' then do;
        DeathDate = DateLstCntct;
        DeathDate_miss = DateLstCntct_miss;
        end;
    /* Adjust DateBase for consistency when MMDD or MM is missing */
    if (DateBase_miss ^= '') and (DateLstCntct_miss = '') and (DateBase > DateLstCntct) then
        DateBase = DateLstCntct;
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    /* For cancer patients, set the first primary indicator */
    select (sequence_number);
        when (0,1) FirstPrimary=1;
        otherwise FirstPrimary=0;
        end; /* Select */
    %end; /* Cancer patient data */
    /* QC checks */
    if (BirthDate > DateBase) then
        putlog "### Warning - birth date is after the base date for person:"
            person_id BirthDate DateBase;
    if (DateBase > DateLstCntct) then
        putlog "### Warning - base date is after the date of last contact for person:"
            person_id DateBase DateLstCntct;
    if (Status = 'Died') and (DateLstCntct > DeathDate) then
        putlog "### Warning - date of last contact is after the date of death for person:"
            person_id DateLstCntct DeathDate;
    if (BirthDate_miss = '') and (DateBase_miss = '') then do;
        AgeBase_calc = int(yrdif(BirthDate, DateBase,"AGE"));
        if AgeBase_calc ^= AgeBase then
            putlog "### Warning - inconsistent base age for person:"
                person_id AgeBase BirthDate DateBase AgeBase_calc;
        end;
    format DateBase DateLstCntct DeathDate BirthDate DATE9.;
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    keep PersID Status
        DateBase DateBase_miss BaseYear AgeBase
        DateLstCntct DateLstCntct_miss
        DeathDate DeathDate_miss
        BirthDate BirthDate_miss
        sequence_number FirstPrimary;  /* Comment out for testing */
    rename sequence_number = SeqNum;
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
    keep PersID Status
        DateBase DateBase_miss BaseYear AgeBase
        DateLstCntct DateLstCntct_miss
        DeathDate DeathDate_miss
        BirthDate BirthDate_miss;  /* Comment out for testing */
    %end; /* Cohort participant data */
run;

/* Sort to check for duplicate PersIDs - should not be any */
proc sort data=InPersons2 nodupkeys; by PersID; run;


/* Prep LN address data */
/* Sort LN address data and remove any duplicate records */
proc sort data=InAddrsLN noduprecs out=InAddrsLN_nodups dupout=InAddrsLN_dups;
    by person_id addr_street addr_city addr_st addr_zip
        addr_dt_first_seen addr_dt_last_seen;
run;

/* Clean up LN address data */
data InAddrsLN2;
    length PersID $8 AddrID $14 AddrStreet AddrCity $50 AddrSt $2 AddrZIP $10 ZIP3text $5
        Lat Lon 8 HaveLatLon $2 GeocodeLevel $16 Geo_Accuracy $20;
    retain seqno;
    set InAddrsLN_nodups;
    by person_id;
    if length(person_id) > 8 then
        putlog "### Warning person_id length greater than 8 for person:" person_id;
    PersID = substr(person_id,1,8);
    /* Generate a unique address ID */
    if first.person_id then seqno = 1;
    else seqno = seqno + 1;
    AddrID = PersID || 'LN' || put(seqno,Z4.);
    /* Set standard address fields */
    AddrStreet = upcase(compbl(addr_street));
    AddrStreet = compress(AddrStreet,','); /* Remove commas */
    AddrStreet = tranwrd(AddrStreet,'\','/'); /* Change back slashes to forward slashes */
    AddrStreet = tranwrd(AddrStreet,'&','AND'); /* Change ampersands to 'AND' */
    AddrStreet = tranwrd(AddrStreet,'@','AT'); /* Change at signs to 'AT' */
    AddrCity = upcase(compbl(addr_city));
    AddrSt = upcase(addr_st);
    AddrZIP = addr_zip;
    /* Geocode processing */
    if ((AddrSt in ('AA','AE','AP')) /* Overseas APO/DPO address */
        or (substr(AddrZIP,1,5) = '20521')) /* Overseas State Dept. address */
        and ((Lat ^= .) or (Lon ^= .)) then do;
        putlog "### Overriding geocoding for overseas address: "
            AddrID AddrCity AddrSt AddrZip Lat Lon;
        Lat=.; Lon=.; Geo_Accuracy='';
        end;
    if (Lat = 0) and (Lon = 0) then do;
        putlog "### Overriding geocoding for address with lat=lon=0: "
            AddrID AddrCity AddrSt AddrZip Lat Lon;
        Lat=.; Lon=.; Geo_Accuracy='';
        end;
    if Lat ^= . then HaveLat = 'Y'; else HaveLat = 'N';
    if Lon ^= . then HaveLon = 'Y'; else HaveLon = 'N';
    HaveLatLon = HaveLat || HaveLon;
    /* Set GeocodeLevel based on Geo_Accuracy value */
    /* For LN addresses, we assume the Geo_Accuracy text string is a
        match locator name from an Esri-type geocoding process */
    %SetGeoLevel(geoType=MatchLocator);
    /* Add code here to clean up specific addresses ... */
    if person_id = '00000000' and
        AddrStreet = 'Street' and
        AddrCity = 'City' and AddrSt = 'St' and AddrZIP = 'WrongZIP' then do;
        AddrZIP = 'RightZIP';
        end;
    /* Clean up misspelled city names - for example ... */
    if AddrCity = 'ABBEVIFLLE' then AddrCity = 'ABBEVILLE'; /* Correct spelling error */
    /* Fill in missing state abbreviations  - for example ... */
    if AddrZip = '70085' and AddrCity = 'ST BERNARD' and AddrSt in ('','ZZ') then AddrSt = 'LA';
    /* Final processing */
    ZIP3text = substr(AddrZIP,1,3); /* For the ZIP code validity check */
    keep PersID AddrID AddrStreet AddrCity AddrSt AddrZIP ZIP3text
        Lat Lon HaveLatLon GeocodeLevel Geo_Accuracy
        addr_dt_first_seen addr_dt_last_seen;
run;

/* Run validity checks on AddrStreet and AddrCity values and
   fix any detected issues by adding code to the cleanup step above */
%CheckAddrStreetCity(addrSource=LN);

/* Run ZIP code validity checks and create a review spreadsheet with any errors */
%CheckAddrZIP(addrSource=LN);

/* Add date info and status from person data to LN addresses and */
/*   clean up LN dates: impute missing values and convert to SAS date values. */
/*   This code assumes that the year first seen and year last seen are never missing. */
proc sort data=InAddrsLN2; by PersID; run;
proc sort data=InPersons2; by PersID; run;
data InAddrsLN3;
    merge InAddrsLN2 (in=inAddr)
        InPersons2 (in=inPerson
            keep=PersID DateLstCntct DateLstCntct_miss
                Status DeathDate DeathDate_miss BirthDate BirthDate_miss);
    by PersID;
    if inAddr;
    if not inPerson then putlog "### Missing person data for address record, AddrID:" AddrID;
    length FromDate 8 FromDate_miss $8 ToDate 8 ToDate_miss $8;
    /* Break LN from date and to date into components */
    if substr(addr_dt_first_seen,1,4) = '' then
        putlog "### Unexpected missing first seen year for LN address: " AddrID;
    else addr_dt_first_seen_yyyy = input(substr(addr_dt_first_seen,1,4),BEST.);
    if substr(addr_dt_first_seen,5,2) = '' then addr_dt_first_seen_mm = .;
    else addr_dt_first_seen_mm = input(substr(addr_dt_first_seen,5,2),BEST.);
    if substr(addr_dt_last_seen,1,4) = '' then
        putlog "### Unexpected missing last seen year for LN address: " AddrID;
    else addr_dt_last_seen_yyyy = input(substr(addr_dt_last_seen,1,4),BEST.);
    if substr(addr_dt_last_seen,5,2) = '' then  addr_dt_last_seen_mm = .;
    else addr_dt_last_seen_mm = input(substr(addr_dt_last_seen,5,2),BEST.);
    /* Impute missing month values */
    if addr_dt_first_seen_mm = . then do;  /* Just have a from-year, no from-month */
        addr_dt_first_seen_mm = 1; /* Assume January */
        FromDate_miss = 'MM';
        end;
    if addr_dt_last_seen_mm = . then do;  /* Just have a to-year, no to-month */
        addr_dt_last_seen_mm = 12; /* Assume December */
        ToDate_miss = 'MM';
        end;
    /* Set FromDate: use the first of the month */
    if addr_dt_first_seen_mm ^= . then
        FromDate = mdy(addr_dt_first_seen_mm, 1, addr_dt_first_seen_yyyy);
    /* Set ToDate: use the last of the month */
    if addr_dt_last_seen_mm ^= . then do;
        if addr_dt_last_seen_mm < 12 then do;
            nextmonth = addr_dt_last_seen_mm + 1;
            nextyear = addr_dt_last_seen_yyyy;
            end;
        else do;
            nextmonth = 1;
            nextyear = addr_dt_last_seen_yyyy + 1;
            end;
        ToDate = mdy(nextmonth, 1, nextyear) - 1;  /* One day before the first of the next month */
        end;
    if ToDate ^= . then YearsAtAddr = yrdif(FromDate,ToDate);
    /* Flag any addresses with dates outside birth and death dates */
    if FromDate < BirthDate then TrimBirthFrom = 1;
    if ToDate < BirthDate then TrimBirthTo = 1;
    if Status = 'Died' and (FromDate > DeathDate) then TrimDeathFrom = 1;
    if Status = 'Died' and (ToDate > DeathDate) then TrimDeathTo = 1;
    format FromDate ToDate DATE9. YearsAtAddr 8.2;
    drop addr_dt_: nextmonth nextyear ZIP3text; /* Comment out for testing */
run;

/* Explore frequencies if desired:
proc freq data=InAddrsLN3;
    table FromDate_miss / list missing;
    table ToDate_miss / list missing;
    table TrimBirthFrom*TrimBirthTo / list missing;
    table TrimDeathFrom*TrimDeathTo / list missing;
run;
proc freq data=InAddrsLN3;
    table HaveLatLon / list missing;
    table HaveLatLon*GeocodeLevel / list missing;
run;
proc freq data=InAddrsLN3;
    table AddrSt / list missing;
run;
/* */


/* Prep event address data */
/* Sort event address data by person_id, date, type, and sequence_number
    and remove any duplicate records */
proc sort data=InAddrsEvent noduprecs dupout=InAddrsEvent_dups;
    by person_id type sequence_number
        addr_street addr_city addr_st addr_zip addr_date;
run;

/* Clean up event address data and split out any records with unknown addresses */
data InAddrsEvent2 InAddrsEvent_Unk;
    length PersID $8 AddrID $14 sequence_number 8
        AddrStreet AddrCity $50 AddrSt $2 AddrZIP $10 ZIP3text $3
        Lat Lon 8 HaveLatLon $2 GeocodeLevel $16 Geo_Accuracy $20
        AddrDate 8 AddrDate_miss $8;
    retain seqno;
    set InAddrsEvent;
    by person_id;
    if length(person_id) > 8 then
        putlog "### Warning person_id length greater than 8 for person:" person_id;
    PersID = substr(person_id,1,8);
    /* Generate a unique address ID */
    if first.person_id then seqno = 1;
    else seqno = seqno + 1;
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    if type = 'addr-dx' then
        AddrID = PersID || 'Ca' || put(seqno,Z2.) || 'Dx'; /* Address at diagnosis */
    else if type = 'addr-curr' then
        AddrID = PersID || 'Ca' || put(seqno,Z2.) || 'Cu'; /* Current address */
    else putlog "### Unexpected address type for person: " person_id type;
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
    if type = 'addr-base' then
        AddrID = PersID || 'Co' || put(seqno,Z2.) || 'Bl'; /* Address at Baseline */
    else if type = 'addr-curr' then
        AddrID = PersID || 'Co' || put(seqno,Z2.) || 'Cu'; /* Current address */
    else if substr(type,1,8) = 'addr-fup' then
        AddrID = PersID || 'Co' || put(seqno,Z2.) || 'Fu'; /* Follow-up address */
    else putlog "### Unexpected address type for person: " person_id type;
    %end; /* Cohort participant data */
    /* Set standard address fields */
    AddrStreet = upcase(compbl(addr_street));
    AddrStreet = compress(AddrStreet,','); /* Remove commas */
    AddrStreet = tranwrd(AddrStreet,'\','/'); /* Change back slashes to forward slashes */
    AddrStreet = tranwrd(AddrStreet,'&','AND'); /* Change ampersands to 'AND' */
    AddrStreet = tranwrd(AddrStreet,'@','AT'); /* Change at signs to 'AT' */
    AddrCity = upcase(compbl(addr_city));
    AddrSt = upcase(addr_st);
    AddrZIP = addr_zip;
    /* Geocode processing */
    if ((AddrSt in ('AA','AE','AP')) /* Overseas APO/DPO address */
        or (substr(AddrZIP,1,5) = '20521')) /* Overseas State Dept. address */
        and ((Lat ^= .) or (Lon ^= .)) then do;
        putlog "### Overriding geocoding for overseas address: "
            AddrID AddrCity AddrSt AddrZip Lat Lon;
        Lat=.; Lon=.; Geo_Accuracy='';
        end;
    if (Lat = 0) and (Lon = 0) then do;
        putlog "### Overriding geocoding for address with lat=lon=0: "
            AddrID AddrCity AddrSt AddrZip Lat Lon;
        Lat=.; Lon=.; Geo_Accuracy='';
        end;
    if Lat ^= . then HaveLat = 'Y'; else HaveLat = 'N';
    if Lon ^= . then HaveLon = 'Y'; else HaveLon = 'N';
    HaveLatLon = HaveLat || HaveLon;
    /* Set GeocodeLevel based on Geo_Accuracy value */
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    /* For cancer event addresses, we assume the Geo_Accuracy text string is a
        coded value based on the NAACCR GIS Coordinate Quality standard */
    %SetGeoLevel(geoType=QualityCode);
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
    /* For cohort event addresses, we assume the Geo_Accuracy text string is a
        match locator name from an Esri-type geocoding process */
    %SetGeoLevel(geoType=MatchLocator);
    %end; /* Cohort participant data */
    /* Convert the address date to a SAS date value */
    %ConvertDate(dateInVar=addr_date,dateOutVar=AddrDate);
    if AddrDate = . then AddrDate_miss = 'YYYYMMDD';
    /* Add code here to clean up specific address issues ... */
    if PersID = '00000000' and
        AddrStreet = 'Street' and
        AddrCity = 'City' and AddrSt = 'State' and AddrZIP = 'WrongZIP' then do;
        AddrZIP = 'FixedZIP';
        end;
    /* Clean up misspelled city names - for example ... */
    if AddrCity = 'ABBEVIFLLE' then AddrCity = 'ABBEVILLE'; /* Correct spelling error */
    /* Fill in missing state abbreviations - for example ... */
    if AddrZip = '70085' and AddrCity = 'ST BERNARD' and AddrSt in ('','ZZ') then AddrSt = 'LA';
    /* Final processing */
    ZIP3text = substr(AddrZIP,1,3); /* For the ZIP code validity check */
    /* Split out records with unknown addresses -
        for example using various codes that are sometimes used for missing values ...
        users should modify this code as needed. */
    if AddrCity in ('','04','05','06','07','08','13','UNKNOWN','UNK') and
        AddrZip in ('','5','6','7','8','9','N','88888','99999','000') then
        output InAddrsEvent_Unk;
    else output InAddrsEvent2;
    format AddrDate DATE9.;
    keep PersID AddrID AddrStreet AddrCity AddrSt AddrZIP ZIP3text
        Lat Lon HaveLatLon GeocodeLevel Geo_Accuracy
        AddrDate AddrDate_miss type sequence_number; /* */
    rename sequence_number = SeqNum;
run;

/* Explore frequencies if desired
proc freq data=InAddrsEvent2;
    table HaveLatLon / list missing;
    table HaveLatLon*GeocodeLevel / list missing;
run;
proc freq data=InAddrsEvent2;
    table AddrSt / list missing;
    table AddrDate_miss / list missing;
run;
/* */

/* Run validity checks on AddrStreet and AddrCity values and
   fix any detected issues by adding code to the cleanup step above */
%CheckAddrStreetCity(addrSource=Event);

/* Run ZIP code validity checks and create a review spreadsheet with any errors */
%CheckAddrZIP(addrSource=Event);

/* Add date and status info from person data to event addresses */
proc sort data=InAddrsEvent2; by PersID; run;
proc sort data=InPersons2; by PersID; run;
data InAddrsEvent3;
    merge InAddrsEvent2 (in=inAddr)
        InPersons2 (in=inPerson
            keep=PersID DateBase DateBase_miss DateLstCntct DateLstCntct_miss
                Status DeathDate DeathDate_miss BirthDate BirthDate_miss
                %if &studyType. = %quote(CanReg) %then %do;
                SeqNum rename=(SeqNum=DxSeqNum)
                %end;
                );
    by PersID;
    if inAddr;
    if not inPerson then putlog "### Missing person data for address record, AddrID:" AddrID;
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    /* For cancer registry data, identify the primary baseline (diagnosis) address */
    if SeqNum = DxSeqNum then do;
        PrimBaseAddr = 'Y';
        /* Adjust AddrDate if different from DateBase and based on missing info */
        if (AddrDate ^= DateBase) and (AddrDate_miss ^= '') then AddrDate = DateBase;
        end;
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
    /* For cohort studies, there will only be one baseline address per person
        so treat each as primary */
    if type = 'addr-base' then do;
        PrimBaseAddr = 'Y';
        /* Adjust AddrDate if different from DateBase and based on missing info */
        if (AddrDate ^= DateBase) and (AddrDate_miss ^= '') then AddrDate = DateBase;
        end;
    %end; /* Cohort participant data */
    /* If AddrDate is missing for a current address, use the date of last contact */
    if (type = 'addr-curr') and (AddrDate = .) then do;
        AddrDate = DateLstCntct;
        AddrDate_miss = 'LC:' || DateLstCntct_miss;
        end;
    if AddrDate = . then putlog "### Missing address date for address record, AddrID:" AddrID;
    /* Flag any addresses with dates outside birth and death dates */
    if AddrDate <= BirthDate then do;
        TrimBirth = 1;
        putlog "### Warning address date before date of birth, AddrID:" AddrID;
        end;
    if Status = 'Died' and (AddrDate > DeathDate) then do;
        TrimDeath = 1;
        /* Override address date with date of death */
        AddrDate = DeathDate;
        AddrDate_miss = 'DoD:' || DeathDate_miss;
        end;
    /* Special processing for event address dates - convert single date to a date range:
        Set the FromDate to the first day of the month based on the &eventAddrBefMos parameter
        Set the ToDate to the last day of the month based on the &eventAddrAftMos parameter */
    FirstOfMonth = mdy(month(AddrDate),1,year(AddrDate)); /* First day of the month */
    FromDate = intnx('month',FirstOfMonth,1-&eventAddrBefMos.); /* Back up &eventAddrBefMos. months */
    ToDate = intnx('month',FirstOfMonth,1+&eventAddrAftMos.); /* Add &eventAddrAftMos. months */
    ToDate = ToDate - 1; /* Last day of the previous month */
    /* QC check - AddrDate and DateBase */
    if (PrimBaseAddr = 'Y') and (AddrDate ^= DateBase) then
        putlog "### Unexpected difference between AddrDate and DateBase for PrimBaseAddr, AddrID: "
            AddrID AddrDate DateBase;
    format FromDate ToDate FirstOfMonth DATE9.;
    drop SeqNum DateBase DateBase_miss FirstOfMonth; /* Comment out for testing */
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    drop DxSeqNum;
    %end; /* Cancer patient data */
run;

/* Explore frequencies if desired:
proc freq data=InAddrsEvent3;
    table type*AddrDate_miss / list missing;
    table type*TrimBirth*TrimDeath / list missing;
run;
/* */


/* Combine the two address files and prepare for matching */
data Addrs_All;
    length PersID $8 AddrID $14 AddrSource $5 AddrType $8
        StreetNum $10 StreetName first_word $50
        AddrStreet_edit AddrStreet AddrCity $50 AddrSt $2 AddrZIP $10;
    set InAddrsLN3
        InAddrsEvent3;
    if substr(addrID,9,2) = 'LN' then do;
        AddrSource = 'LN';
        AddrType = 'LN';
        end;
    else do;
        AddrSource = 'Evnt';
        AddrType = cats('Evnt',upcase(substr(type,6,1)),substr(type,7,3));
        end;
    first_word = scan(AddrStreet,1,' ');
    if verify(first_word,'0123456789-/ ') = 0 then do;
        StreetNum = first_word;
        StreetName = upcase(substr(AddrStreet,length(first_word)+2));
        end;
    else if (length(first_word) > 1) and
            (verify(substr(first_word,1,length(first_word)-1),'0123456789-/ ') = 0)
            then do; /* A number followed by a letter */
        StreetNum = first_word;
        StreetName = upcase(substr(AddrStreet,length(first_word)+2));
        end;
    else if (index(AddrStreet,' BOX ') > 0) then do; /* PO BOX or RR n BOX */
        StreetNum = ''; /* Leave the street number blank */
        StreetName = substr(AddrStreet,1,index(AddrStreet,' BOX ')+4); /* Remove the box number */
        if upcase(StreetName) = 'PO BOX' then /* For PO Box addresses, ... */
            AddrZIP = substr(AddrZIP,1,5); /* ... also remove the box number from the ZIP code */
        end;
    else StreetName = upcase(AddrStreet);
    if StreetName = "*NA*" then do;
        StreetName = '';
        putlog "### StreetName of NA set to blanks, AddrID:" AddrID;
        end;
    /* If the next-to-last word in the StreetName is APT, LOT, STE, or UNIT,
        remove it and what follows */
    if (scan(StreetName,-2,' ') = 'APT') and (scan(StreetName,1,' ') ^= 'APT') then
        StreetName = substr(StreetName,1,index(StreetName,' APT '));
    if (scan(StreetName,-2,' ') = 'LOT') and (scan(StreetName,1,' ') ^= 'LOT') then
        StreetName = substr(StreetName,1,index(StreetName,' LOT '));
    if (scan(StreetName,-2,' ') = 'STE') and (scan(StreetName,1,' ') ^= 'STE') then
        StreetName = substr(StreetName,1,index(StreetName,' STE '));
    if (scan(StreetName,-2,' ') = 'UNIT') and (scan(StreetName,1,' ') ^= 'UNIT') then
        StreetName = substr(StreetName,1,index(StreetName,' UNIT '));
    AddrStreet_edit = catx(' ',StreetNum,StreetName);
    AddrCity = upcase(AddrCity);
    if AddrCity = "*NA*" then do;
        AddrCity = '';
        putlog "### AddrCity of NA set to blanks, AddrID:" AddrID;
        end;
    format Lat Lon 12.6;
    keep PersID AddrID AddrSource AddrType
        StreetNum StreetName AddrStreet AddrStreet_edit AddrCity AddrSt AddrZIP
        GeocodeLevel Lat Lon FromDate ToDate PrimBaseAddr;
    rename AddrStreet = AddrStreet_orig
        AddrStreet_edit = AddrStreet;
run;

/* Sort and check for duplicate keys - should not be any */
proc sort data=Addrs_All nodupkeys; by PersID AddrID; run;


/* Assign address priorities based on address type and geocoding quality */
/* This code should be modified as needed for each application.
    Address priorities are numeric values used to determine processing order
    and handling of overlaps.  Higher values are processed first and are more likely
    to include the full address duration (FromDate to ToDate). */
/* Priorities are assigned as follows:
    5: primary event address at diagnosis or baseline (highest priority)
    4: other event address with good geocode
    3: LexisNexis address with good geocode
    2: other event address with poor or no geocode
    1: other LexisNexis address with poor or no geocode (lowest priority) */
data Addrs_All2;
    set Addrs_All;
    GeoLvlNum = input(substr(GeocodeLevel,1,1),BEST.);
    if      (AddrSource = 'Evnt') and (PrimBaseAddr = 'Y') then AddrPrty = 5;
    else if (AddrSource = 'Evnt') and (GeoLvlNum <= &geoLvlMax.) then AddrPrty = 4;
    else if (AddrSource = 'LN') and (GeoLvlNum <= &geoLvlMax.) then AddrPrty = 3;
    else if (AddrSource = 'Evnt') and (GeoLvlNum > &geoLvlMax.) then AddrPrty = 2;
    else if (AddrSource = 'LN') and (GeoLvlNum > &geoLvlMax.) then AddrPrty = 1;
    drop GeoLvlNum; /* Keep for debugging */
run;


/* Keep a copy of the cleaned Person and address SAS datasets */
options compress=yes;
data RHISTLIB.Persons (label="Step 00: Info for each patient/participant");
    set InPersons2;
    %if &testSubset. = %quote(True) %then %do;
    if &subsetCond; /* Keep only records that meet this condition */
    %end;
run;
data RHISTLIB.Addrs_All (label="Step 00: All input addresses");
    set Addrs_All2;
    %if &testSubset. = %quote(True) %then %do;
    if &subsetCond; /* Keep only records that meet this condition */
    %end;
run;
options compress=no;


/* Export addresses to a tab-delimited text file for use by Match*Pro */
data Addrs_All_export;
    length PersID $8 AddrID $14 StreetNum $10 StreetName $50
        AddrStreet AddrCity $50 AddrSt $2 AddrZIP $10
        GeocodeLevel $16 Lat Lon 8 LatLon $25;
    set Addrs_All2;
    %if &testSubset. = %quote(True) %then %do;
    if &subsetCond; /* Keep only records that meet this condition */
    %end;
    /* Add a combined LatLog field for MatchPro */
    if (Lat ^= .) and (Lon ^= .) then
        LatLon = catx(',',put(Lat,12.6),put(Lon,12.6));
    /* For matching, we don't need the address source and type fields, the date fields,
        the original Lat and Lon fields, the address priority info, or the original
        AddrStreet field */
    drop AddrSource AddrType FromDate ToDate Lat Lon AddrPrty PrimBaseAddr AddrStreet_orig;
run;
PROC EXPORT DATA= Addrs_All_export
            OUTFILE= "&path.\MatchPro_Stuff\Addrs_All.txt"
            DBMS=TAB REPLACE;
     PUTNAMES=YES;
run;


/* Generate PDF report */
title1 "00_LoadAndClean";

title2 "Program parameters";
data temp_Parameters;
    length Parameter $25 Value $100;
    Parameter="studyType"; Value="&studyType."; output;
    Parameter="folderName"; Value="&folderName."; output;
    Parameter="eventAddrBefMos"; Value="&eventAddrBefMos."; output;
    Parameter="eventAddrAftMos"; Value="&eventAddrAftMos."; output;
    Parameter="testSubset"; Value="&testSubset."; output;
    Parameter="subsetCond"; Value="&subsetCond."; output;
    Parameter="geoLvlMax"; Value="&geoLvlMax."; output;
    Parameter="inPersons file"; Value="&inPersons."; output;
    Parameter="inAddrsLN file"; Value="&inAddrsLN."; output;
    Parameter="inAddrsEvent file"; Value="&inAddrsEvent."; output;
run;
proc print data=temp_Parameters;
    id Parameter;
run;

title2 "Person data: person characteristics";
%if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
title2 "Cancer patient data: patient characteristics";
%end; /* Cancer patient data */
%if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
title2 "Cohort participant data: participant characteristics";
%end; /* Cohort participant data */
proc freq data=RHISTLIB.Persons;
    table BaseYear / list missing;
    table Status / list missing;
run;

%if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
title2 "Cancer patient data: cancer characteristics";
proc freq data=RHISTLIB.Persons;
    table FirstPrimary / list missing;
    table SeqNum*FirstPrimary / list missing;
run;
%end; /* Cancer patient data */

title2 "Person data: missing date info";
%if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
title2 "Cancer patient data: missing date info";
%end; /* Cancer patient data */
%if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
title2 "Cohort participant data: missing date info";
%end; /* Cohort participant data */
proc freq data=RHISTLIB.Persons;
    table DateBase_miss / list missing;
    table DateLstCntct_miss / list missing;
    table DeathDate_miss / list missing;
    table BirthDate_miss / list missing;
run;

title2 "Person data: addresses per person";
%if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
title2 "Cancer patient data: addresses per person";
%end; /* Cancer patient data */
%if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
title2 "Cohort participant data: addresses per person";
%end; /* Cohort participant data */
/* Get number of addresses per person */
proc sort data=RHISTLIB.Addrs_All out=temp_Addrs; by PersID AddrID; run;
data temp_Addrs_Counts;
    length PersID $8 AddrCount_Total AddrCount_LN AddrCount_Evnt AddrCount_EvntBase AddrCount_EvntCurr 8;
    retain AddrCount_LN AddrCount_Evnt AddrCount_EvntBase AddrCount_EvntCurr 0;
    set temp_Addrs;
    by PersID;
    if AddrType = 'LN' then AddrCount_LN = AddrCount_LN + 1;
    else do; /* Must be and event address */
        AddrCount_Evnt = AddrCount_Evnt + 1;
        if AddrType = 'EvntCurr' then AddrCount_EvntCurr = AddrCount_EvntCurr + 1;
        if AddrType in ('EvntDx','EvntBase') then AddrCount_EvntBase = AddrCount_EvntBase + 1;
        end;
    if last.PersID then do;
        AddrCount_Total = AddrCount_LN + AddrCount_Evnt;
        AddrCount_EvntOther = AddrCount_Evnt - AddrCount_EvntBase - AddrCount_EvntCurr;
        output;
        AddrCount_LN=0;  AddrCount_Evnt=0;  AddrCount_EvntBase=0;  AddrCount_EvntCurr=0;
        end;
    keep PersID AddrCount_Total AddrCount_LN AddrCount_Evnt
        AddrCount_EvntBase AddrCount_EvntCurr AddrCount_EvntOther;
run;
proc means data=temp_Addrs_Counts maxdec=4
    min p25 median mean p75 max;
    var AddrCount_Total AddrCount_LN AddrCount_Evnt
        AddrCount_EvntBase AddrCount_EvntCurr AddrCount_EvntOther;
run;
ods pdf STARTPAGE=NO;
proc freq data=temp_Addrs_Counts;
    table AddrCount_LN / list missing;
    table AddrCount_Evnt / list missing;
    table AddrCount_EvntBase / list missing;
    table AddrCount_EvntCurr / list missing;
    table AddrCount_EvntOther / list missing;
run;
ods pdf STARTPAGE=YES;


title2 "Combined address data: distribution by source, type, and priority";
proc freq data=RHISTLIB.Addrs_All;
    table AddrSource / list missing;
    table AddrType / missing;
    table AddrType*PrimBaseAddr / list missing;
    table AddrType*AddrPrty*PrimBaseAddr / list missing;
run;

title2 "Combined address data: distribution by state";
proc freq data=RHISTLIB.Addrs_All;
    table AddrSt / list missing;
run;

title2 "Combined address data: geocoding info";
proc freq data=RHISTLIB.Addrs_All;
    table GeocodeLevel / missing;
    table AddrType*GeocodeLevel / list missing;
    table AddrPrty*PrimBaseAddr*AddrType*GeocodeLevel / list missing;
run;


title2 "LN address data: missing date info and years at address";
proc freq data=InAddrsLN3;
    table FromDate_miss / list missing;
    table ToDate_miss / list missing;
run;
ods pdf STARTPAGE=NO;
proc means data=InAddrsLN3 maxdec=4
    min p25 median mean p75 max;
    var YearsAtAddr;
run;
ods pdf STARTPAGE=YES;

title2 "LN address data: birth and death date trimming flags";
proc freq data=InAddrsLN3;
    table TrimBirthFrom*TrimBirthTo / list missing;
    table TrimDeathFrom*TrimDeathTo / list missing;
run;


title2 "Event address data: missing date info";
proc freq data=InAddrsEvent3;
    table type*AddrDate_miss / list missing;
run;

title2 "Event address data: birth and death date trimming flags";
proc freq data=InAddrsEvent3;
    table TrimBirth / list missing;
    table TrimDeath / list missing;
run;

title2 "Event address data: unused records with missing address info";
proc print data=InAddrsEvent_Unk;
    id PersID AddrID;
    var type AddrCity AddrSt AddrZIP;
run;

ods pdf close;
