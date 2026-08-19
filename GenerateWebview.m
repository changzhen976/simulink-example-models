function GenerateWebview(targetRef)
% GenerateWebview.m
% Automatically export all git-tracked Simulink models (.slx) in the
% current repository to web views under <gitroot>/WebView/<version>/
%
% Additionally, for each model, export calibration parameters (标定量)
% from the corresponding .sldd data dictionary files to a CSV file
% containing: variable name, data type, value, and description (comment).
%
% Usage:
%   GenerateWebview               % Export the tag on HEAD (error if none)
%   GenerateWebview('V0.0.1')     % Export the tag 'V0.0.1'
%
% Only tags are supported.  The export always runs from a temporary git
% worktree pinned to the tag, so the exported content is an exact snapshot
% of the tagged revision (uncommitted changes are ignored).
%
% After the web view export, gen_model_path_csv.py is invoked (from the
% ORIGINAL repository, not the worktree) to generate the per-version
% path/URL CSV automatically.
%
% Robustness measures:
%   - Every /lib/ folder in the worktree is temporarily added to the
%     MATLAB path, so linked blocks (e.g. DelayOnOff) resolve during
%     load_system.  Otherwise slwebview silently skips those subtrees.
%   - load_system is guarded with lastwarn: unresolved library links
%     abort the export of that model loudly instead of exporting an
%     incomplete diagram.
%   - After the CSV is generated, its "Model Path" rows are verified
%     against the actual subsystem set of each exported model.  Ghost
%     rows (paths that no longer exist in the model, e.g. exported from
%     a stale shadowed copy) fail the run.
%
% Version folder naming logic:
%   Always the tag name (e.g. V0.0.1).

% =========================================================================
%   Resolve original repository root (where WebView/ output lives)
% =========================================================================
[status, origGitRoot] = system('git rev-parse --show-toplevel');
if status ~= 0
    error('Git root not found. Make sure git is installed and you are inside a repository.');
end
origGitRoot = strtrim(origGitRoot);

% =========================================================================
%   Parse optional targetRef argument (tags only)
% =========================================================================
if nargin < 1
    % --- No argument: require HEAD to carry a tag ---
    [~, headTagOut] = system('git tag --points-at HEAD');
    headTagOut = strtrim(headTagOut);
    if isempty(headTagOut)
        error(sprintf(['HEAD has no tag.  Tag the current commit first, e.g.:\n' ...
            '    git tag -a V0.0.2 -m "release V0.0.2"\n' ...
            'or pass an existing tag explicitly: GenerateWebview(''V0.0.2'')']));
    end
    headTagLines = strsplit(headTagOut, newline);
    targetRef = strtrim(headTagLines{1});
    fprintf('No argument given: using tag ''%s'' found on HEAD.\n\n', targetRef);
end

% --- Validate the target reference ---
[vfyStatus, targetHash] = system(['git rev-parse --verify "', targetRef, '"']);
if vfyStatus ~= 0
    error('Invalid git reference: ''%s''.  Only tags are supported.', targetRef);
end
targetHash = strtrim(targetHash);

% --- The resolved commit must carry a tag (reject branches / bare hashes) ---
[~, tagOutput] = system(sprintf('git tag --points-at "%s"', targetHash));
tagOutput = strtrim(tagOutput);
if isempty(tagOutput)
    error(['Reference ''%s'' does not point to a tagged commit.  ' ...
           'Only tags are supported.  Create one with: git tag -a <name>'], ...
          targetRef);
end
tagLines = strsplit(tagOutput, newline);
folderName = strtrim(tagLines{1});

% =========================================================================
%   Create temporary worktree for the tag snapshot
% =========================================================================
tempSuffix = [datestr(now, 'yyyymmdd_HHMMSS'), '_', targetHash(1:7)];
worktreePath = fullfile(tempdir, ['webview_export_', tempSuffix]);
[wtStatus, wtMsg] = system(sprintf('git worktree add --detach "%s" "%s"', ...
    worktreePath, targetRef));
if wtStatus ~= 0
    error('Failed to create git worktree at ''%s'': %s', worktreePath, strtrim(wtMsg));
end

% --- Register clean-up of the temporary worktree ---
cleanupWorktree = onCleanup(@() removeWorktree(worktreePath));

% The working git root for this export is the temporary worktree
gitRoot = worktreePath;

fprintf('=== Exporting tag: %s ===\n', targetRef);
fprintf('  Commit:  %s\n', targetHash);
fprintf('  Worktree: %s\n', worktreePath);
fprintf('  Output:   %s\\%s\\\n\n', origGitRoot, folderName);

% =========================================================================
%   From here onward, all file operations happen under gitRoot.
%   Output always lands in origGitRoot/WebView/<folderName>/
% =========================================================================

% --- Create output directories (always in the original repo) ---
webviewRoot = fullfile(origGitRoot, 'WebView');
if ~exist(webviewRoot, 'dir')
    mkdir(webviewRoot);
end

targetFolder = fullfile(webviewRoot, folderName);
if ~exist(targetFolder, 'dir')
    mkdir(targetFolder);
end

% --- Save original working directory and switch to git root ---
origDir = pwd;
cleanupObj = onCleanup(@() cd(origDir));
cd(gitRoot);

% --- Get list of .slx files ---
% Strategy: union of git-tracked + untracked-but-not-ignored, so the
% script works even before the initial commit (relies on .gitignore to
% exclude slprj/, *.slxc, *_ert_rtw/, etc.). Library models under any
% /lib/ folder are excluded.
[~, trackedOut] = system('git ls-files "*.slx"');
[~, othersOut]  = system('git ls-files --others --exclude-standard "*.slx"');
slxCombined = strtrim([trackedOut, newline, othersOut]);
slxLines = strsplit(slxCombined, newline);
slxLines = slxLines(~cellfun(@isempty, slxLines));

% Exclude library models under any /lib/ folder
isLib = cellfun(@(p) ~isempty(regexp(lower(p), '(^|/)lib/', 'once')), slxLines);
libLines = slxLines(isLib);
slxLines = slxLines(~isLib);

% --- Put every /lib/ folder on the MATLAB path (worktree-relative) ---
% Linked blocks (e.g. DelayOnOff) only resolve when their library is on
% the path; without this, slwebview silently skips those subtrees.
libDirs = unique(cellfun(@(p) fullfile(gitRoot, fileparts(p)), libLines, ...
    'UniformOutput', false));
if ~isempty(libDirs)
    addpath(libDirs{:});
    fprintf('Added %d library folder(s) to MATLAB path for link resolution.\n', ...
        numel(libDirs));
end
cleanupLibPath = onCleanup(@() removeLibPaths(libDirs)); %#ok<NASGU>

% Collected during the export loop, verified after CSV generation
exportedModels = cell(0, 2);   % {modelName, expectedSystems}
verifyIssues = {};             % fatal verification problems

if isempty(slxLines)
    error('No .slx files found (neither git-tracked nor untracked-non-ignored).');
end

% --- Get list of .sldd files (same dual strategy) ---
[~, trSldd]  = system('git ls-files "*.sldd"');
[~, othSldd] = system('git ls-files --others --exclude-standard "*.sldd"');
slddLines = strsplit(strtrim([trSldd, newline, othSldd]), newline);
slddLines = slddLines(~cellfun(@isempty, slddLines));

fprintf('Exporting %d model(s) to:\n  %s\n  (tracked + untracked, excluding /lib/ libraries)\n\n', ...
        length(slxLines), targetFolder);

% --- Export each model ---
for i = 1:length(slxLines)
    slxPath = slxLines{i};
    [~, modelName, ~] = fileparts(slxPath);

    fprintf('[%d/%d] Exporting ''%s'' ... ', i, length(slxLines), modelName);

    % If the model is already loaded (e.g. cached from current workspace),
    % force-close it so we load the correct revision from the worktree.
    if bdIsLoaded(modelName)
        close_system(modelName, 0);
    end

    % Load the model from the worktree / git root using absolute path.
    % lastwarn guard: unresolved library links must abort loudly (they
    % would otherwise silently produce an incomplete export).
    % cd to the model folder first so relative references (e.g. the
    % model's data dictionary file name) resolve correctly.
    absSlxPath = fullfile(gitRoot, slxPath);
    modelDir = fileparts(absSlxPath);
    prevDir = pwd;
    try
        cd(modelDir);
        lastwarn('SLWV_LOAD_GUARD', '');
        load_system(absSlxPath);
        [lwMsg, lwId] = lastwarn;
        if ~strcmp(lwMsg, 'SLWV_LOAD_GUARD')
            if ~isempty(regexpi(strcat(lwMsg, lwId), 'librar', 'once'))
                warning('Unresolved library link in %s: %s', slxPath, lwMsg);
                fprintf(2, 'FAILED (unresolved library link; is its /lib/ folder on the path?)\n');
                close_system(modelName, 0);
                cd(prevDir);
                verifyIssues{end+1} = sprintf('%s: unresolved library link (%s)', ...
                    modelName, lwMsg); %#ok<AGROW>
                continue;
            else
                fprintf('  (load warning: %s)\n', lwMsg);
            end
        end
        cd(prevDir);
    catch ME
        cd(prevDir);
        warning('Failed to load %s: %s', slxPath, ME.message);
        fprintf(2, 'SKIPPED (load error)\n');
        continue;
    end

    % Export web view (zip only, no unzipped folder)
    exportOk = false;
    try
        slwebview(modelName, ...
            'PackageFolder', targetFolder, ...
            'ViewFile', 'off', ...
            'PackagingType', 'zipped');
        fprintf('DONE\n');
        exportOk = true;
    catch ME
        warning('Failed to export web view for %s: %s', modelName, ME.message);
        fprintf(2, 'FAILED\n');
    end

    % Record the model's actual system set for post-export verification.
    % Ground truth = canvas subsystems UNION live Stateflow objects:
    % slwebview walks the model's system records, which include charts
    % (and even zombie charts whose blocks were deleted from the canvas
    % but are still attached to the Stateflow machine).
    if exportOk
        expectedSystems = [modelName; find_system(modelName, ...
            'LookUnderMasks', 'all', 'FollowLinks', 'off', ...
            'BlockType', 'SubSystem')];
        % Live Stateflow objects (charts + Simulink Function subcharts).
        % NOTE: '-isa' does not match the abstract Stateflow.ChartObject,
        % Path wildcards are unsupported, and Simulink Function subcharts
        % (class Simulink.SubSystem inside a chart) report an incomplete
        % Path, so build their full path from the parent chart's path.
        rt = sfroot();
        prefSlash = [modelName, '/'];
        charts = rt.find('-isa', 'Stateflow.Chart');
        charts = charts(arrayfun(@(o) strncmp(o.Path, prefSlash, ...
            numel(prefSlash)), charts));
        sfPaths = arrayfun(@(o) o.Path, charts, 'UniformOutput', false);
        for ci = 1:numel(charts)
            kids = charts(ci).getChildren();
            for kj = 1:numel(kids)
                kid = kids(kj);
                if isa(kid, 'Simulink.SubSystem') && isprop(kid, 'Name')
                    sfPaths{end+1} = [charts(ci).Path, '/', kid.Name]; %#ok<AGROW>
                end
            end
        end
        if ~isempty(sfPaths)
            expectedSystems = unique([expectedSystems; sfPaths(:)]);
        end
        exportedModels(end+1, 1) = {modelName};       %#ok<AGROW>
        exportedModels(end, 2) = {expectedSystems};   %#ok<AGROW>
    end

    % Close the model without saving
    close_system(modelName, 0);

    % --- Export SLDD calibration parameters to CSV ---
    [slxFolder, slxBaseName, ~] = fileparts(slxPath);

    % Find all .sldd files in the same directory as the model
    matchingSldds = {};
    for j = 1:length(slddLines)
        [slddFolder, ~, ~] = fileparts(slddLines{j});
        if strcmp(slddFolder, slxFolder)
            matchingSldds{end+1} = slddLines{j}; %#ok<AGROW>
        end
    end

    if ~isempty(matchingSldds)
        fprintf('  Exporting parameters from %d .sldd file(s) ... ', length(matchingSldds));
        try
            exportSlddParameters(matchingSldds, targetFolder, slxBaseName, gitRoot);
            fprintf('DONE\n');
        catch ME
            warning('Failed to export sldd parameters for %s: %s', modelName, ME.message);
            fprintf(2, 'FAILED\n');
        end
    else
        fprintf(2, '  No .sldd file found for model ''%s''\n', modelName);
    end
end

fprintf('\nAll models processed. Output folder: %s\n', targetFolder);

% =========================================================================
%   Generate the path/URL CSV via gen_model_path_csv.py (best-effort)
%   NOTE: use the copy in the ORIGINAL repository (not the worktree), so
%   the latest script version runs even when the tag snapshot is older.
% =========================================================================
csvScript = fullfile(origGitRoot, 'gen_model_path_csv.py');
if exist(csvScript, 'file') == 2
    csvOutDir = fullfile(webviewRoot, 'webview_links');
    csvCmd = sprintf('python "%s" --tag "%s" --webview-root "%s" --out "%s"', ...
        csvScript, folderName, webviewRoot, csvOutDir);
    fprintf('\n=== Generating path/URL CSV ===\n  %s\n\n', csvCmd);
    [csvStatus, csvMsg] = system(csvCmd);
    if csvStatus ~= 0
        warning('CSV generation failed (exit code %d):\n%s', csvStatus, csvMsg);
    end
else
    warning('gen_model_path_csv.py not found at %s; CSV skipped.', csvScript);
end

% =========================================================================
%   Post-export verification: every CSV row must correspond to a system
%   that really exists in one of the exported models.  Ghost rows mean
%   stale content was exported (e.g. a shadowed model copy in the MATLAB
%   session or a leftover folder from a previous export).
%   Subsystems missing from the CSV are reported as info only, because
%   slwebview by design skips linked/masked subsystems.
% =========================================================================
if exist(csvScript, 'file') == 2 && ~isempty(exportedModels)
    csvFile = fullfile(webviewRoot, 'webview_links', [folderName, '.csv']);
    if exist(csvFile, 'file') == 2
        verifyIssues = verifyCsvAgainstModels(csvFile, exportedModels, verifyIssues);
    else
        verifyIssues{end+1} = 'path/URL CSV was not generated';
    end
end

if ~isempty(verifyIssues)
    fprintf(2, '\n=== VERIFY ISSUES (%d) ===\n', numel(verifyIssues));
    for k = 1:numel(verifyIssues)
        fprintf(2, '  [%d] %s\n', k, verifyIssues{k});
    end
    error('GenerateWebview:verifyFailed', ...
        'Export verification failed with %d issue(s); see log above.', ...
        numel(verifyIssues));
end
fprintf('\nExport verification passed.\n');

end  % <<< main function end

% =========================================================================
%   Helper function: removeWorktree
%   Removes a git worktree and deletes the directory.
% =========================================================================
function removeWorktree(wtPath)
    % Try to prune the worktree from git, then clean up the directory
    [~, ~] = system(sprintf('git worktree remove "%s" --force', wtPath));
    % If the directory still exists (e.g. git cleanup failed), force-delete it
    if exist(wtPath, 'dir')
        [~, ~] = rmdir(wtPath, 's');
    end
end

% =========================================================================
%   Helper function: removeLibPaths
%   Removes the /lib/ folders that were temporarily added to the path.
% =========================================================================
function removeLibPaths(libDirs)
    p = path;
    for k = 1:numel(libDirs)
        % Only remove if still present (the worktree cleanup may have
        % already dropped it, which would otherwise emit a warning).
        if contains(p, libDirs{k})
            try
                rmpath(libDirs{k});
            catch
            end
        end
    end
end

% =========================================================================
%   Helper function: verifyCsvAgainstModels
%   Compares the generated path/URL CSV against each model's recorded
%   subsystem set.  Appends fatal issues for ghost rows (CSV paths that
%   exist in no exported model); prints info lines for model subsystems
%   absent from the CSV (slwebview skips linked/masked ones by design).
%   Only column 1 ("Model Path") is used, so the check is schema-agnostic.
% =========================================================================
function issues = verifyCsvAgainstModels(csvFile, exportedModels, issues)

% --- Read CSV lines, drop comments and header ---
% UTF-8 encoding: strips the BOM written by the generator script.
fid = fopen(csvFile, 'r', 'n', 'UTF-8');
if fid == -1
    issues{end+1} = ['cannot open CSV for verification: ' csvFile];
    return;
end
raw = textscan(fid, '%s', 'Delimiter', '\n');
fclose(fid);
lines = raw{1};
% Strip UTF-8 BOM on the first line (MATLAB fopen does not remove it)
if ~isempty(lines) && ~isempty(regexp(lines{1}, char(65279), 'once'))
    lines{1} = strrep(lines{1}, char(65279), '');
end
lines = lines(~cellfun(@(l) isempty(strtrim(l)), lines));
% Drop comment lines ('#' possibly csv-quoted as "\"# ...\"")
isComment = cellfun(@(l) ~isempty(regexpi(l, '^\s*"?#', 'once')), lines);
lines = lines(~isComment);
if isempty(lines)
    issues{end+1} = ['CSV is empty: ' csvFile];
    return;
end
csvPaths = cellfun(@(l) strtrim(strtok(l, ',')), lines(2:end), ...
    'UniformOutput', false);

% --- Per-model ghost check ---
nModels = size(exportedModels, 1);
matchedByAny = false(size(csvPaths));
for m = 1:nModels
    modelName = exportedModels{m, 1};
    sysSet = exportedModels{m, 2};
    pref = [modelName, '/'];
    isMine = cellfun(@(p) strcmp(p, modelName) || strncmp(p, pref, numel(pref)), ...
        csvPaths);
    matchedByAny = matchedByAny | isMine;
    mine = csvPaths(isMine);

    % Ghost rows: in CSV but not in the model (fatal)
    known = cellfun(@(p) any(strcmp(sysSet, p)), mine);
    ghosts = mine(~known);
    for g = ghosts'
        issues{end+1} = sprintf('ghost path in CSV (not in model): %s', g{1}); %#ok<AGROW>
    end

    % Missing subsystems: in model but not in CSV (info only)
    inCsv = cellfun(@(s) any(strcmp(mine, s)), sysSet);
    missing = sysSet(~inCsv);
    if ~isempty(missing)
        fprintf(['  [verify][info] %s: %d subsystem(s) not in CSV ' ...
            '(skipped by slwebview, e.g. linked/masked):\n'], ...
            modelName, numel(missing));
        for s = missing'
            fprintf('      %s\n', s{1});
        end
    end
end

% --- Rows belonging to no exported model at all (fatal) ---
orphans = csvPaths(~matchedByAny);
for o = orphans'
    issues{end+1} = sprintf('ghost model rows in CSV (model not exported this run): %s', o{1}); %#ok<AGROW>
end

end

% =========================================================================
%   Helper function: scanSectionForParameters
%   Scans a dictionary section for Simulink.Parameter entries and
%   appends their properties to allParams.
% =========================================================================
function allParams = scanSectionForParameters(ddSec, allParams, slddFileName)
    try
        entries = find(ddSec);
    catch
        return;
    end

    for i = 1:length(entries)
        entry = entries(i);

        % Only process Simulink.Parameter entries
        try
            entryObj = getValue(entry);
        catch
            continue;
        end
        if ~isa(entryObj, 'Simulink.Parameter')
            continue;
        end

        % Only export entries whose data source matches this SLDD file
        % (skip entries inherited from referenced/base dictionaries)
        try
            entrySrc = entry.DataSource;
            [~, entrySrcName, entrySrcExt] = fileparts(entrySrc);
            [~, slddBase, slddExt] = fileparts(slddFileName);
            if ~strcmpi([entrySrcName, entrySrcExt], [slddBase, slddExt])
                continue;
            end
        catch
            % If we can't determine DataSource, include the entry
        end

        % Extract parameter properties
        row = extractParameterRow(entry, entryObj);
        allParams = [allParams; row]; %#ok<AGROW>
    end
end

% =========================================================================
%   Helper function: extractParameterRow
%   Extracts Variable Name, DataType, Value, and Description from
%   a Simulink data dictionary entry and its resolved object.
% =========================================================================
function row = extractParameterRow(entry, entryObj)
    % Variable Name
    varName = entry.Name;

    % Data Type
    try
        dataType = entryObj.DataType;
    catch
        dataType = 'unknown';
    end

    % Value: convert to a string-friendly format
    try
        val = entryObj.Value;
        if isempty(val)
            valStr = '';
        elseif isnumeric(val)
            if isscalar(val)
                valStr = num2str(val, 16);
            elseif numel(val) <= 100
                % Use mat2str to produce full array representation, e.g. [0 1 2 5;1 2 3 5]
                valStr = mat2str(val);
            else
                % For very large arrays, truncate to first 100 elements + dimension info
                dims = size(val);
                dimStr = strjoin(cellstr(num2str(dims(:))), 'x');
                valStr = ['[', dimStr, ' numeric (too large to display)]'];
            end
        elseif islogical(val)
            if val
                valStr = 'true';
            else
                valStr = 'false';
            end
        elseif isstring(val) || ischar(val)
            valStr = char(val);
        else
            valStr = class(val);
        end
    catch
        valStr = '<error reading value>';
    end

    % Description / Comment
    try
        desc = entryObj.Description;
        if isempty(desc)
            desc = '';
        end
    catch
        desc = '';
    end

    row = {varName, dataType, valStr, desc};
end

% =========================================================================
%   Helper function: exportSlddParameters
%   Exports all Simulink.Parameter entries from the given .sldd files
%   to a single CSV file.
% =========================================================================
function exportSlddParameters(slddPaths, outputFolder, modelBaseName, gitRoot)
    % slddPaths    - cell array of .sldd file paths (relative to git root)
    % outputFolder  - destination folder for the CSV
    % modelBaseName - base name of the model, used for CSV file naming
    % gitRoot       - root of the git worktree (for absolute path resolution)

    % Collect all parameter data
    allParams = {};

    % Dictionary sections to scan for Simulink.Parameter entries
    sectionNames = {'Design Data', 'Configurations', 'Other Data'};

    for i = 1:length(slddPaths)
        slddPath = slddPaths{i};
        % Use absolute path to ensure we load the worktree copy
        % (not a cached handle from the current workspace)
        absSlddPath = fullfile(gitRoot, slddPath);

        if exist(absSlddPath, 'file') ~= 2
            warning('SLDD file not found: %s', absSlddPath);
            continue;
        end

        % Open the data dictionary using absolute path
        try
            ddObj = Simulink.data.dictionary.open(absSlddPath);
            cleanupDD = onCleanup(@() closeAndDiscard(ddObj)); %#ok<NASGU>
        catch ME
            warning('Failed to open data dictionary %s: %s', slddPath, ME.message);
            continue;
        end

        % Scan each relevant section for Simulink.Parameter entries
        for s = 1:length(sectionNames)
            try
                sect = getSection(ddObj, sectionNames{s});
                allParams = scanSectionForParameters(sect, allParams, slddPath);
            catch
                % Section may not exist or may be empty; skip silently
            end
        end

        % onCleanup (cleanupDD) will automatically close the dictionary
        % when it goes out of scope at the next loop iteration or function exit.
        % Do NOT manually call close/clear here — it would trigger a
        % double-close exception that corrupts the outer cd(origDir) cleanup.
    end

    % Write CSV file
    csvPath = fullfile(outputFolder, [modelBaseName, '_parameters.csv']);
    fid = fopen(csvPath, 'w', 'n', 'UTF-8');
    if fid == -1
        error('Failed to create CSV file: %s', csvPath);
    end
    cleanupFid = onCleanup(@() fclose(fid));

    % Write header
    fprintf(fid, 'Variable Name,Data Type,Value,Comment\n');

    % Write data rows (escape commas, quotes, and newlines in cell values)
    for i = 1:size(allParams, 1)
        for col = 1:4
            cellVal = allParams{i, col};
            % If value contains comma, quote, or newline, wrap in quotes
            % and escape internal quotes
            if contains(cellVal, {',', '"', newline})
                cellVal = strrep(cellVal, '"', '""');
                cellVal = ['"', cellVal, '"'];
            end
            fprintf(fid, '%s', cellVal);
            if col < 4
                fprintf(fid, ',');
            end
        end
        fprintf(fid, newline);
    end

    fprintf('Exported %d parameter(s) to %s\n', size(allParams, 1), csvPath);
end

% =========================================================================
%   Helper function: closeAndDiscard
%   Close a Simulink data dictionary without saving changes.
% =========================================================================
function closeAndDiscard(ddObj)
    try
        ddObj.close();
    catch
        % Silently ignore close errors
    end
end