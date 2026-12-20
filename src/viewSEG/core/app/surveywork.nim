## Project changes waiting for active survey work.
## This module keeps the leave operations available to the survey state and the
## project open and close paths. The leave decision belongs to `lifecycle`.

import lifecycle

export SurveyLeave, deferClose, takeClose, deferOpen, hasOpen, takeOpen, cancelLeave
