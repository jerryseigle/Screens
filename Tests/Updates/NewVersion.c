// Stands in for the new version in the update check: it notes that it was opened, and where from, then closes.
#include <stdio.h>
#include <string.h>

int main(int count, char **arguments) {
    char path[4096];
    snprintf(path, sizeof path, "%s", arguments[0]);
    char *bundle = strstr(path, "/Test.app");
    if (!bundle) return 1;
    strcpy(bundle, "/opened");
    FILE *note = fopen(path, "w");
    if (!note) return 1;
    fprintf(note, "new\n");
    fclose(note);
    return 0;
}
