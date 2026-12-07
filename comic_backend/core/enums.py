from enum import Enum


class ResultCode(Enum):
    SUCCESS = 200
    BAD_REQUEST = 400
    NOT_FOUND = 404
    INTERNAL_ERROR = 500


class ContentType(Enum):
    COMIC = "comic"
    VIDEO = "video"
