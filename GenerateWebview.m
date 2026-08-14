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
%   GenerateWebview               % Export current working tree (HEAD)
%   GenerateWebview('v1.0')       % Export the tag 'v1.0'
%   GenerateWebview('feature_x')  % Export the branch 'feature_x'
%   GenerateWebview('abc1234')    % Export commit abc1234
%
% When a target reference is specified, a temporary git worktree is
% created for that revision, the export is performed from that worktree,
% and the worktree is automatically cleaned up afterward.  Output always
% lands in the original repository's WebView/ folder.
%
% Version folder naming logic:
%   - Ref has a tag         => use the tag name
%   - Ref is a named branch => use <branch>_<short-hash>
%   - Otherwise              => use commit_<short-hash>

% =========================================================================
%   Resolve original repository root (where WebView/ output lives)
% =========================================================================
[status, origGitRoot] = system('git rev-parse --show-toplevel');
if status ~= 0
    error('Git root not found. Make sure git is installed and you are inside a repository.');
end
origGitRoot = strtrim(origGitRoot);

% =========================================================================
%   Parse optional targetRef argument
% =========================================================================
if nargin < 1
    targetRef = '';
end
useWorktree = ~isempty(targetRef);

% =========================================================================
%   Determine working directory (gitRoot) and clean-up hook
% =========================================================================
if useWorktree
    % --- Validate the target reference ---
    [vfyStatus, targetHash] = system(['git rev-parse --verify "', targetRef, '"']);
    if vfyStatus ~= 0
        error('Invalid git reference: ''%s''.  Provide a valid tag, branch, or commit hash.', targetRef);
    end
    targetHash = strtrim(targetHash);

    % --- Create a temporary worktree for the target revision ---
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

    % --- Determine the version folder name from the target ref ---
    % 1) Check for tags pointing at this commit
    [~, tagOutput] = system(sprintf('git tag --points-at "%s"', targetHash));
    tagOutput = strtrim(tagOutput);
    if ~isempty(tagOutput)
        tagLines = strsplit(tagOutput, newline);
        folderName = strtrim(tagLines{1});
    else
        % 2) Check if targetRef is a named branch (not a bare hash or HEAD~...)
        branchName = resolveBranchName(targetRef);
        if ~isempty(branchName)
            folderName = [branchName, '_', targetHash(1:7)];
        else
            folderName = ['commit_', targetHash(1:7)];
        end
    end

    fprintf('=== Exporting revision: %s ===\n', targetRef);
    fprintf('  Commit:  %s\n', targetHash);
    fprintf('  Worktree: %s\n', worktreePath);
    fprintf('  Output:   %s/%s/\n\n', origGitRoot, folderName);
else
    % --- Export from current working tree (original behavior) ---
    gitRoot = origGitRoot;

    % --- Get current commit hash (graceful fallback when no commits yet) ---
    [hashStatus, hash] = system('git rev-parse HEAD');
    hash = strtrim(hash);
    hasCommits = (hashStatus == 0 && ~isempty(hash));

    % --- Get current branch name (works even without commits) ---
    [~, branch] = system('git symbolic-ref --short HEAD');
    branch = strtrim(branch);
    if isempty(branch)
        branch = '';
    end

    % --- Check for tags pointing at HEAD (only when commits exist) ---
    tagOutput = '';
    if hasCommits
        [~, tagOutput] = system('git tag --points-at HEAD');
        tagOutput = strtrim(tagOutput);
    end

    % --- Determine the version folder name ---
    if ~isempty(tagOutput)
        tagLines = strsplit(tagOutput, newline);
        folderName = strtrim(tagLines{1});
    elseif hasCommits && (~strcmpi(branch, 'main') && ~strcmpi(branch, 'master'))
        shortHash = hash(1:7);
        folderName = [branch, '_', shortHash];
    else
        % No commits yet, or on main/master: use timestamp
        folderName = [datestr(now, 'yyyy-mm-dd_HH-MM-SS'), '_NewestModelView'];
    end
end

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
slxLines = slxLines(~isLib);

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

    % Load the model from the worktree / git root using absolute path
    absSlxPath = fullfile(gitRoot, slxPath);
    try
        load_system(absSlxPath);
    catch ME
        warning('Failed to load %s: %s', slxPath, ME.message);
        fprintf(2, 'SKIPPED (load error)\n');
        continue;
    end

    % Export web view (zip only, no unzipped folder)
    try
        slwebview(modelName, ...
            'PackageFolder', targetFolder, ...
            'ViewFile', 'off', ...
            'PackagingType', 'zipped');
        fprintf('DONE\n');
    catch ME
        warning('Failed to export web view for %s: %s', modelName, ME.message);
        fprintf(2, 'FAILED\n');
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
%   Helper function: resolveBranchName
%   If targetRef is a named branch (not a bare hash), returns the branch
%   name; otherwise returns ''.
% =========================================================================
function branchName = resolveBranchName(ref)
    % Check if ref is a local branch
    [s, ~] = system(sprintf('git show-ref --verify --heads "refs/heads/%s"', ref));
    if s == 0
        branchName = strtrim(ref);
        return;
    end
    % Check if ref is a remote branch
    [s, ~] = system(sprintf('git show-ref --verify --heads "refs/remotes/origin/%s"', ref));
    if s == 0
        branchName = strtrim(ref);
        return;
    end
    % Check if targetRef is exactly a branch name using git rev-parse --symbolic-full-name
    [s, out] = system(sprintf('git rev-parse --symbolic-full-name "%s"', ref));
    if s == 0
        out = strtrim(out);
        if startsWith(out, 'refs/heads/')
            branchName = extractAfter(out, 'refs/heads/');
            return;
        elseif startsWith(out, 'refs/remotes/')
            branchName = extractAfter(out, strfind(out, '/'));
            % strip the remote name prefix
            parts = strsplit(branchName, '/');
            if length(parts) >= 2
                branchName = strjoin(parts(2:end), '/');
            end
            return;
        end
    end
    branchName = '';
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